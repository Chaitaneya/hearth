-- Tests for 0008: notes from your Secret Santa, muting, reporting, "I have their gift".
\set QUIET on
\o /dev/null
create function pg_temp.expect_error(q text, want text, label text) returns void language plpgsql as $$
begin
  execute q;
  raise exception 'FAIL %: expected error %, got none', label, want;
exception when others then
  if sqlerrm <> want and sqlstate <> want then raise exception 'FAIL %: expected %, got % (%)', label, want, sqlstate, sqlerrm; end if;
end $$;
create function pg_temp.ok(cond boolean, label text) returns void language plpgsql as $$
begin if cond is not true then raise exception 'FAIL %', label; end if; end $$;
create function pg_temp.h(s text) returns text language sql as $$ select encode(sha256(convert_to(s, 'UTF8')), 'hex') $$;
create function pg_temp.uid(i int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-0000009' || lpad(i::text, 5, '0'))::uuid $$;
create function pg_temp.entry(p uuid, c uuid) returns jsonb language sql as $$
  select x from jsonb_array_elements(public.api_my_missions(p)) x where (x->'circle'->>'id')::uuid = c
$$;

insert into auth.users select pg_temp.uid(i), 'nt' || i || '@example.com' from generate_series(1, 12) i;
set role service_role;
select public.api_me(pg_temp.uid(i), 'nt' || i || '@example.com', 'Nt ' || i) from generate_series(1, 12) i;
create temp table t (k text primary key, v jsonb);

-- a circle of 5: the organizer and Ana, Ben, Cy, Dee
insert into t values ('c', public.api_create_circle(pg_temp.uid(1), 'Notes', 1, now() + interval '9 days', 'Asia/Kolkata'));
select public.api_join_circle(pg_temp.uid(i + 2), (select v->>'invite_code' from t where k = 'c'), (array['Ana', 'Ben', 'Cy', 'Dee'])[i + 1])
from generate_series(0, 3) i;
select pg_temp.expect_error($q$select public.api_send_note(pg_temp.uid(2), (select (v->>'id')::uuid from t where k = 'c'), 1, 'hello')$q$, 'not_found', 'no notes before the draw');
select public.api_draw_now(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'c'));
-- Ana (uid 2) is the Santa in these tests; g is her giftee
reset role;
insert into t select 'g', to_jsonb(giftee_id) from hearth.assignments where circle_id = (select (v->>'id')::uuid from t where k = 'c') and santa_id = pg_temp.uid(2);
create function pg_temp.c() returns uuid language sql as $$ select (v->>'id')::uuid from t where k = 'c' $$;
create function pg_temp.g() returns uuid language sql as $$ select (v #>> '{}')::uuid from t where k = 'g' $$;
grant select on t to service_role;
set role service_role;

-- ── writing ──
insert into t values ('sent', public.api_send_note(pg_temp.uid(2), pg_temp.c(), 1, '  Hope this week   is kind to you.  '));
select pg_temp.ok((select v->>'body' = 'Hope this week is kind to you.' from t where k = 'sent'), 'a note is tidied (spaces squashed)');
select pg_temp.ok((select (v->>'deliver_at')::timestamptz > now()
                          and extract(hour from (v->>'deliver_at')::timestamptz at time zone 'Asia/Kolkata') = 7
                          and ((v->>'deliver_at')::timestamptz at time zone 'Asia/Kolkata')::date = (now() at time zone 'Asia/Kolkata')::date + 1
                   from t where k = 'sent'), 'it arrives tomorrow at 7 in the morning, circle time');
select pg_temp.ok(pg_temp.entry(pg_temp.uid(2), pg_temp.c()) -> 'missions' -> 0 -> 'note_today' ->> 'body' = 'Hope this week is kind to you.', 'the Santa sees today''s note waiting to go');
select pg_temp.ok(jsonb_array_length(pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'notes') = 0, 'the giftee sees nothing until it arrives');
select public.api_send_note(pg_temp.uid(2), pg_temp.c(), 1, 'Changed my mind: have a cozy week!');
select pg_temp.ok(pg_temp.entry(pg_temp.uid(2), pg_temp.c()) -> 'missions' -> 0 -> 'note_today' ->> 'body' = 'Changed my mind: have a cozy week!', 'today''s note can be changed before it goes');
reset role;
select pg_temp.ok((select count(*) = 1 from hearth.notes where circle_id = pg_temp.c() and santa_id = pg_temp.uid(2)), 'one note a day: changing it doesn''t add another');
set role service_role;
select pg_temp.expect_error($q$select public.api_send_note(pg_temp.uid(2), pg_temp.c(), 1, repeat('x', 151))$q$, 'too_long', 'at most 150 characters');
select pg_temp.expect_error($q$select public.api_send_note(pg_temp.uid(2), pg_temp.c(), 1, '   ')$q$, 'note_required', 'an empty note is refused');
select pg_temp.expect_error($q$select public.api_send_note(pg_temp.uid(2), pg_temp.c(), 2, 'hi')$q$, 'not_found', 'only to your own giftee (no loop 2 here)');
select pg_temp.expect_error($q$select public.api_send_note(pg_temp.uid(9), pg_temp.c(), 1, 'hi')$q$, 'not_found', 'not in the circle: no notes');

-- ── arriving ──
reset role;
update hearth.notes set deliver_at = now() - interval '1 minute' where circle_id = pg_temp.c() and santa_id = pg_temp.uid(2);
set role service_role;
insert into t values ('got', pg_temp.entry(pg_temp.g(), pg_temp.c()));
select pg_temp.ok((select jsonb_array_length(v->'notes') = 1 and v->'notes'->0->>'body' = 'Changed my mind: have a cozy week!'
                          and (v->'notes'->0->>'loop')::int = 1 and v->'notes'->0 ? 'id' and v->'notes'->0 ? 'at' from t where k = 'got'),
                  'the next morning the giftee has the note');
select pg_temp.ok((select not (v::text like '%Ana%') and not (v::text like '%' || pg_temp.uid(2) || '%') from t where k = 'got'),
                  'the note never says who wrote it');
select pg_temp.ok(pg_temp.entry(pg_temp.uid(2), pg_temp.c()) -> 'missions' -> 0 -> 'note_today' = 'null'::jsonb, 'once it has arrived it isn''t "waiting" any more');
select pg_temp.expect_error($q$select public.api_send_note(pg_temp.uid(2), pg_temp.c(), 1, 'one more today')$q$, 'notes_closed', 'a note that has arrived can''t be changed');
reset role;
update hearth.notes set sent_on = sent_on - 1 where circle_id = pg_temp.c() and santa_id = pg_temp.uid(2);   -- it's tomorrow now
set role service_role;
select public.api_send_note(pg_temp.uid(2), pg_temp.c(), 1, 'Day two: stay warm.');
reset role;
update hearth.notes set deliver_at = now() - interval '30 seconds' where circle_id = pg_temp.c() and santa_id = pg_temp.uid(2) and deliver_at > now();
set role service_role;
select pg_temp.ok(jsonb_path_query_array(pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'notes', '$[*].body') = '["Day two: stay warm.", "Changed my mind: have a cozy week!"]',
                  'a new note each day, newest first');
select pg_temp.ok(jsonb_array_length(pg_temp.entry(pg_temp.uid(3), pg_temp.c()) -> 'notes') = 0 or pg_temp.g() = pg_temp.uid(3), 'nobody else gets them');

-- ── muting ──
select pg_temp.ok((public.api_mute_notes(pg_temp.g(), pg_temp.c(), 1, true) ->> 'muted')::boolean, 'the giftee mutes their Santa');
select pg_temp.ok(jsonb_array_length(pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'notes') = 0, 'their notes disappear');
select pg_temp.ok(pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'muted_loops' = '[1]', 'and the giftee can see notes are off');
select pg_temp.ok((pg_temp.entry(pg_temp.uid(2), pg_temp.c()) -> 'missions' -> 0 ->> 'notes_off')::boolean, 'the Santa is told notes are off');
select pg_temp.expect_error($q$select public.api_send_note(pg_temp.uid(2), pg_temp.c(), 1, 'hello?')$q$, 'notes_off', 'and can''t send more');
select pg_temp.expect_error($q$select public.api_mute_notes(pg_temp.uid(2), pg_temp.c(), 2, true)$q$, 'not_found', 'you can only mute your own Santas');
select public.api_mute_notes(pg_temp.g(), pg_temp.c(), 1, false);
select pg_temp.ok(jsonb_array_length(pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'notes') = 2 and pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'muted_loops' = '[]',
                  'turning notes back on brings them back');

-- ── reporting ──
select pg_temp.expect_error(format($q$select public.api_report_note(pg_temp.uid(2), %L)$q$, pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'notes' -> 0 ->> 'id'),
                            'not_found', 'only the person who got a note can report it');
select pg_temp.ok((public.api_report_note(pg_temp.g(), (pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'notes' -> 0 ->> 'id')::uuid) ->> 'reported')::boolean, 'the giftee reports a note');
select pg_temp.ok(jsonb_array_length(pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'notes') = 1, 'a reported note is hidden at once');
reset role;
select pg_temp.ok((select count(*) = 1 from hearth.reports where kind = 'note' and reporter_id = pg_temp.g()), 'and kept for review');
set role service_role;

-- ── I have their gift ──
select pg_temp.ok((public.api_gift_ready(pg_temp.uid(2), pg_temp.c(), 1, true) ->> 'ready')::boolean, 'the Santa ticks "I have their gift"');
select pg_temp.ok((pg_temp.entry(pg_temp.uid(2), pg_temp.c()) -> 'missions' -> 0 ->> 'gift_ready')::boolean, 'it stays ticked');
select pg_temp.ok((select (public.api_my_circle(pg_temp.uid(1), pg_temp.c()) ->> 'gifts_ready')::int = 1
                          and (public.api_my_circle(pg_temp.uid(1), pg_temp.c()) ->> 'gifts_total')::int = 5), 'the organizer sees 1 of 5 gifts ready');
select pg_temp.ok(not ((public.api_my_circle(pg_temp.uid(1), pg_temp.c()) -> 'people')::text like '%ready%'), 'never whose');
select pg_temp.ok(not (public.api_my_circle(pg_temp.uid(3), pg_temp.c()) ? 'gifts_ready'), 'only the organizer sees the count');
select public.api_gift_ready(pg_temp.uid(2), pg_temp.c(), 1, false);
select pg_temp.ok((public.api_my_circle(pg_temp.uid(1), pg_temp.c()) ->> 'gifts_ready')::int = 0, 'unticking takes it back');
select pg_temp.expect_error($q$select public.api_gift_ready(pg_temp.uid(9), pg_temp.c(), 1, true)$q$, 'not_found', 'only your own missions');

-- ── from a Mac ──
select public.api_connect_start(pg_temp.uid(2), pg_temp.h('NTCODE02'));
select public.api_connect_finish(pg_temp.h('NTCODE02'), pg_temp.h('nt-token-2'));
reset role;
update hearth.notes set sent_on = sent_on - 1 where circle_id = pg_temp.c() and santa_id = pg_temp.uid(2);
set role service_role;
select pg_temp.ok(public.api_device_note(pg_temp.h('nt-token-2'), pg_temp.c(), 1, 'Written on my Mac') ->> 'body' = 'Written on my Mac', 'a Mac can send a note');
select pg_temp.ok((public.api_device_ready(pg_temp.h('nt-token-2'), pg_temp.c(), 1, true) ->> 'ready')::boolean, 'and tick the gift');
select pg_temp.ok((select (x -> 'missions' -> 0 ->> 'gift_ready')::boolean and x -> 'missions' -> 0 -> 'note_today' ->> 'body' = 'Written on my Mac'
                   from jsonb_array_elements(public.api_device_sync(pg_temp.h('nt-token-2')) -> 'missions') x where (x->'circle'->>'id')::uuid = pg_temp.c()),
                  'and syncs it back');
select pg_temp.ok(not (public.api_device_sync(pg_temp.h('nt-token-2'))::text like '%santa%'), 'still nothing says who anyone''s Santa is');
select pg_temp.ok((public.api_device_mute(pg_temp.h('nt-token-2'), pg_temp.c(), 1, true) ->> 'muted')::boolean
                  and not (public.api_device_mute(pg_temp.h('nt-token-2'), pg_temp.c(), 1, false) ->> 'muted')::boolean, 'a Mac turns notes from your Santa off and on');
select pg_temp.expect_error($q$select public.api_device_mute(pg_temp.h('nt-token-2'), pg_temp.c(), 2, true)$q$, 'not_found', 'only loops you have');

-- ── switched off, and closing at the exchange ──
reset role;
update hearth.flags set enabled = true where key = 'notes_paused';
set role service_role;
select pg_temp.expect_error($q$select public.api_send_note(pg_temp.uid(3), pg_temp.c(), 1, 'hi')$q$, 'notes_paused', 'notes can be switched off');
reset role;
update hearth.flags set enabled = false where key = 'notes_paused';
-- the exchange is two hours away: tonight's note arrives at the exchange, not after it
set session_replication_role = replica;
update hearth.circles set draw_at = now() - interval '3 days', exchange_at = now() + interval '2 hours' where id = pg_temp.c();
set session_replication_role = origin;
set role service_role;
insert into t values ('soon', public.api_send_note(pg_temp.uid(3), pg_temp.c(), 1, 'See you soon'));
reset role;
select pg_temp.ok((select (t.v ->> 'deliver_at')::timestamptz = x.exchange_at from t, hearth.circles x where t.k = 'soon' and x.id = pg_temp.c()),
                  'a note written on exchange day arrives at the exchange');
set session_replication_role = replica;
update hearth.circles set exchange_at = now() - interval '1 minute' where id = pg_temp.c();
set session_replication_role = origin;
set role service_role;
select pg_temp.expect_error($q$select public.api_send_note(pg_temp.uid(4), pg_temp.c(), 1, 'too late')$q$, 'notes_closed', 'no notes after the exchange');

-- ── a muted Santa is never revealed ──
select public.api_mute_notes(pg_temp.g(), pg_temp.c(), 1, true);
select public.api_reveal_due();
select pg_temp.ok((pg_temp.entry(pg_temp.g(), pg_temp.c()) -> 'santas' -> 0 ->> 'hidden')::boolean, 'muted: stays a mystery, even when everyone finds out');
select pg_temp.ok(pg_temp.entry(pg_temp.uid(3), pg_temp.c()) -> 'santas' -> 0 ? 'name' or pg_temp.g() = pg_temp.uid(3), 'everyone else still finds out');

reset role;
\o
\echo 'all 0008 tests passed'
