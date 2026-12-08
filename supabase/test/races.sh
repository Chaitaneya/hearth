#!/usr/bin/env bash
# Two people at the same moment: one draws names while another joins, leaves or changes settings.
# Run by run.sh (PGHOST/PGPORT set). Each race runs two real sessions side by side.
set -euo pipefail
q() { psql -U postgres -d postgres -X -q -At -v ON_ERROR_STOP=1 "$@"; }
u() { printf '00000000-0000-0000-0000-0000005%05d' "$1"; }
fail() { echo "FAIL $1"; exit 1; }

q -c "insert into auth.users select ('00000000-0000-0000-0000-0000005' || lpad(i::text, 5, '0'))::uuid, 'race' || i || '@example.com' from generate_series(1, 40) i;" >/dev/null
q -c "set role service_role; select public.api_me(('00000000-0000-0000-0000-0000005' || lpad(i::text, 5, '0'))::uuid, 'race' || i || '@example.com', 'Racer ' || i) from generate_series(1, 40) i;" >/dev/null

# a circle with 3 people (organizer = $1), prints "id code"
circle() {
  local org=$1 a=$2 b=$3
  local j; j=$(q -c "set role service_role; select public.api_create_circle('$(u "$org")', 'Race', 1, now() + interval '9 days', 'Asia/Kolkata');")
  local id code; id=$(jq -r .id <<<"$j"); code=$(jq -r .invite_code <<<"$j")
  q -c "set role service_role; select public.api_join_circle('$(u "$a")', '$code', 'A$a'); select public.api_join_circle('$(u "$b")', '$code', 'B$b');" >/dev/null
  echo "$id $code"
}
missions() { q -c "select count(*) from hearth.assignments where circle_id = '$1';"; }
members() { q -c "select count(*) from hearth.members where circle_id = '$1';"; }

# 1. the draw starts first; a join arrives while it's running → the join waits, then is told names are drawn
read -r id code <<<"$(circle 1 2 3)"
(q -c "begin; set role service_role; select public.api_draw_now('$(u 1)', '$id'); select pg_sleep(1.2); commit;" >/dev/null) &
sleep 0.4
out=$(q -c "set role service_role; select public.api_join_circle('$(u 4)', '$code', 'Latecomer');" 2>&1 || true)
wait
grep -q '"late": true' <<<"$out" || fail "join during a draw: $out"
[[ $(members "$id") == 4 && $(missions "$id") == 4 ]] || fail "join during a draw left $(members "$id") members / $(missions "$id") missions"
echo "  ✓ a join during the draw waits, then is slotted in (nobody left without a mission)"

# 2. a join starts first; the draw arrives while it's running → the draw waits and includes them
read -r id code <<<"$(circle 5 6 7)"
(q -c "begin; set role service_role; select public.api_join_circle('$(u 8)', '$code', 'Early'); select pg_sleep(1.2); commit;" >/dev/null) &
sleep 0.4
q -c "set role service_role; select public.api_draw_now('$(u 5)', '$id');" >/dev/null
wait
[[ $(members "$id") == 4 && $(missions "$id") == 4 ]] || fail "draw during a join: $(members "$id") members / $(missions "$id") missions"
echo "  ✓ a draw during a join waits and includes the new person"

# 3. someone leaves while the draw runs → they can't (their loop would break)
read -r id code <<<"$(circle 9 10 11)"
q -c "set role service_role; select public.api_join_circle('$(u 12)', '$code', 'Leaver');" >/dev/null
(q -c "begin; set role service_role; select public.api_draw_now('$(u 9)', '$id'); select pg_sleep(1.2); commit;" >/dev/null) &
sleep 0.4
out=$(q -c "set role service_role; select public.api_leave_circle('$(u 12)', '$id');" 2>&1 || true)
wait
grep -q '"left": true' <<<"$out" || fail "leave during a draw: $out"
[[ $(members "$id") == 3 && $(missions "$id") == 3 ]] || fail "leave during a draw: $(members "$id") members / $(missions "$id") missions"
echo "  ✓ leaving during the draw waits, then the loop is mended around them"

# 4. the organizer changes gifts each while the timer draws → the change is refused
read -r id code <<<"$(circle 13 14 15)"
q -c "update hearth.circles set draw_at = now() - interval '1 minute' where id = '$id';" >/dev/null
(q -c "begin; set role service_role; select public.api_draw_due(); select pg_sleep(1.2); commit;" >/dev/null) &
sleep 0.4
ex=$(q -c "select exchange_at from hearth.circles where id = '$id';")
out=$(q -c "set role service_role; select public.api_update_circle('$(u 13)', '$id', 'Race', 2, '$ex', 'Asia/Kolkata');" 2>&1 || true)
wait
grep -q circle_drawn <<<"$out" || fail "settings during a draw: $out"
[[ $(q -c "select gifts_per_person from hearth.circles where id = '$id';") == 1 ]] || fail "gifts changed after the draw"
echo "  ✓ changing gifts each during the draw is refused"

# 5. two draws at once (organizer + timer) → one draw, not two
read -r id code <<<"$(circle 16 17 18)"
q -c "update hearth.circles set draw_at = now() - interval '1 minute' where id = '$id';" >/dev/null
(q -c "begin; set role service_role; select public.api_draw_now('$(u 16)', '$id'); select pg_sleep(1.2); commit;" >/dev/null) &
sleep 0.4
q -c "set role service_role; select public.api_draw_due();" >/dev/null
wait
[[ $(missions "$id") == 3 ]] || fail "two draws at once: $(missions "$id") missions"
echo "  ✓ the organizer and the timer drawing at once make one draw"

# 6. someone leaves just as the exchange time comes → the timer skips the busy circle, then reveals it next run
read -r id code <<<"$(circle 19 20 21)"
q -c "set role service_role; select public.api_join_circle('$(u 22)', '$code', 'D22'); select public.api_join_circle('$(u 23)', '$code', 'E23'); select public.api_draw_now('$(u 19)', '$id');" >/dev/null
q -c "set session_replication_role = replica; update hearth.circles set draw_at = now() - interval '3 days', exchange_at = now() + interval '0.5 seconds' where id = '$id';" >/dev/null
(q -c "begin; set role service_role; select public.api_leave_circle('$(u 23)', '$id'); select pg_sleep(1.5); commit;" >/dev/null) &
sleep 0.9
q -c "set role service_role; select public.api_reveal_due();" >/dev/null
[[ $(q -c "select status from hearth.circles where id = '$id';") == drawn ]] || fail "the timer revealed a circle mid-leave"
wait
q -c "set role service_role; select public.api_reveal_due();" >/dev/null
[[ $(q -c "select status from hearth.circles where id = '$id';") == revealed && $(members "$id") == 4 && $(missions "$id") == 4 ]] \
  || fail "reveal after a leave: $(q -c "select status from hearth.circles where id = '$id';"), $(members "$id") members / $(missions "$id") missions"
echo "  ✓ a leave as the exchange time comes finishes first; the next timer run reveals"

echo "all races passed"
