-- Tests for 0003_draw.sql. Every failure raises, so psql stops with ON_ERROR_STOP.
\set QUIET on
\o /dev/null

create function pg_temp.expect_error(q text, want text, label text) returns void language plpgsql as $$
begin
  execute q;
  raise exception 'FAIL %: expected error %, got none', label, want;
exception when others then
  if sqlerrm <> want and sqlstate <> want then
    raise exception 'FAIL %: expected %, got % (%)', label, want, sqlstate, sqlerrm;
  end if;
end $$;

create function pg_temp.ok(cond boolean, label text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FAIL %', label; end if;
end $$;

/** Every rule, on a raw draw: each loop is a permutation with no fixed point; no repeated or swapped pairs. */
create function pg_temp.rings_ok(nxt int[], n int, g int) returns boolean language plpgsql as $$
declare k int; i int; p int; q int;
begin
  if cardinality(nxt) <> n * g then return false; end if;
  for k in 1..g loop
    if (select count(distinct v) from unnest(nxt[(k - 1) * n + 1:k * n]) v where v between 1 and n) <> n then return false; end if;
    for i in 1..n loop
      if nxt[(k - 1) * n + i] = i then return false; end if;
      for p in 1..g loop
        if p <> k and nxt[(p - 1) * n + i] = nxt[(k - 1) * n + i] then return false; end if;   -- same person twice
        q := nxt[(k - 1) * n + i];
        if nxt[(p - 1) * n + q] = i then return false; end if;                                  -- a swap
      end loop;
    end loop;
  end loop;
  return true;
end $$;

-- ── the rings, on many sizes (tiny circles are the hard ones) ──
do $$
declare n int; g int; r int; tries int;
begin
  foreach n in array array[3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 16, 25, 60, 150] loop
    for g in 1..3 loop
      continue when n < 2 * g + 1;
      tries := case when n <= 16 then 60 else 8 end;
      for r in 1..tries loop
        if not pg_temp.rings_ok(hearth.draw_rings(n, g), n, g) then
          raise exception 'FAIL draw rules broken for % people, % gifts', n, g;
        end if;
      end loop;
    end loop;
  end loop;
end $$;
select pg_temp.ok(pg_temp.rings_ok(hearth.draw_rings(2000, 3), 2000, 3), 'a 2,000-person circle with 3 gifts each');
select pg_temp.expect_error($q$select hearth.draw_rings(4, 2)$q$, 'not_enough_people', '2 gifts each needs 5 people');

-- ── a real circle ──
insert into auth.users
select ('00000000-0000-0000-0000-0000000003' || lpad(i::text, 2, '0'))::uuid, 'p' || i || '@example.com' from generate_series(1, 9) i;
set role service_role;
select public.api_me(('00000000-0000-0000-0000-0000000003' || lpad(i::text, 2, '0'))::uuid, 'p' || i || '@example.com', 'Person ' || i)
from generate_series(1, 9) i;

create temp table t (k text primary key, v jsonb);
insert into t values ('c', public.api_create_circle('00000000-0000-0000-0000-000000000301', 'Team', 2, now() + interval '12 days', 'Asia/Kolkata'));
select public.api_join_circle(('00000000-0000-0000-0000-0000000003' || lpad(i::text, 2, '0'))::uuid, (select v->>'invite_code' from t where k = 'c'), 'Person ' || i, 'wish ' || i, '{}', '{}', null, null, null, null, null, 'ok')
from generate_series(2, 4) i;
select pg_temp.expect_error(format($q$select public.api_draw_now('00000000-0000-0000-0000-000000000301', %L)$q$, (select v->>'id' from t where k = 'c')), 'not_enough_people', '4 people can''t give 2 gifts each');
select public.api_join_circle('00000000-0000-0000-0000-000000000305', (select v->>'invite_code' from t where k = 'c'), 'Person 5', 'a secret wish', '{tea}', '{}', null, null, null, null, null, 'held');
select pg_temp.expect_error(format($q$select public.api_draw_now('00000000-0000-0000-0000-000000000302', %L)$q$, (select v->>'id' from t where k = 'c')), 'not_organizer', 'only the organizer lights the fire');
select pg_temp.ok((select j ->> 'status' = 'drawn' and (j ->> 'drawn_at')::timestamptz > now() - interval '1 minute'
                   from t, lateral (select public.api_draw_now('00000000-0000-0000-0000-000000000301', (t.v->>'id')::uuid) j) x where k = 'c'),
                  'the organizer lights the fire (and the card says when)');
select pg_temp.expect_error(format($q$select public.api_draw_now('00000000-0000-0000-0000-000000000301', %L)$q$, (select v->>'id' from t where k = 'c')), 'already_drawn', 'no second draw by accident');
reset role;
select pg_temp.ok((select count(*) = 10 from hearth.assignments where circle_id = (select (v->>'id')::uuid from t where k = 'c')), '5 people × 2 gifts = 10 missions');
set role service_role;

-- ── missions ──
insert into t values ('m2', public.api_my_missions('00000000-0000-0000-0000-000000000302'));
select pg_temp.ok((select jsonb_array_length(v) = 1 and jsonb_array_length(v->0->'missions') = 2 from t where k = 'm2'), 'each person gets their 2 missions');
select pg_temp.ok((select v->0->'missions'->0->'giftee'->>'name' <> v->0->'missions'->1->'giftee'->>'name'
                   and v->0->'missions'->0->'giftee'->>'name' <> 'Person 2' from t where k = 'm2'), 'two different people, never yourself');
select pg_temp.ok((select not (v::text like '%santa%') from t where k = 'm2'), 'a mission never says who your own Santa is');
-- whoever has Person 5 sees that a wish is coming, not the held wish itself
reset role;
create temp table p5santa as select santa_id from hearth.assignments where circle_id = (select (v->>'id')::uuid from t where k = 'c') and giftee_id = '00000000-0000-0000-0000-000000000305' limit 1;
grant select on p5santa to service_role;
set role service_role;
select pg_temp.ok((select g->'giftee'->>'wish' is null and (g->'giftee'->>'wish_waiting')::boolean
                   from p5santa, lateral jsonb_array_elements(public.api_my_missions(p5santa.santa_id)->0->'missions') g
                   where g->'giftee'->>'name' = 'Person 5'), 'a wish still being checked isn''t shown');
insert into t values ('o', public.api_my_circle('00000000-0000-0000-0000-000000000301', (select (v->>'id')::uuid from t where k = 'c')));
select pg_temp.ok((select (v->>'opened')::int = 0 and (v->>'can_redraw')::boolean and not (v::text like '%giftee%') from t where k = 'o'), 'the organizer sees counts, never who has whom');
select pg_temp.ok((select public.api_draw_now('00000000-0000-0000-0000-000000000301', (v->>'id')::uuid, true) ->> 'status' = 'drawn' from t where k = 'c'), 'draw again while nobody has opened their mission');
select pg_temp.ok((public.api_open_mission('00000000-0000-0000-0000-000000000303', (select (v->>'id')::uuid from t where k = 'c'), 1) ->> 'opened')::boolean, 'open a mission');
select pg_temp.expect_error(format($q$select public.api_open_mission('00000000-0000-0000-0000-000000000303', %L, 3)$q$, (select v->>'id' from t where k = 'c')), 'not_found', 'there is no third mission');
select pg_temp.ok((select (public.api_my_circle('00000000-0000-0000-0000-000000000301', (v->>'id')::uuid) ->> 'opened')::int = 1 from t where k = 'c'), 'the organizer sees 1 opened');
select pg_temp.expect_error(format($q$select public.api_draw_now('00000000-0000-0000-0000-000000000301', %L, true)$q$, (select v->>'id' from t where k = 'c')), 'mission_opened', 'no drawing again once someone may be shopping');
select pg_temp.expect_error(format($q$select public.api_join_circle('00000000-0000-0000-0000-000000000306', %L, 'Late')$q$, (select v->>'invite_code' from t where k = 'c')), 'circle_drawn', 'joining closes at the draw');

-- ── draw day: the timer draws what's due, and waits when there aren't enough people ──
insert into t values ('due', public.api_create_circle('00000000-0000-0000-0000-000000000306', 'Due', 1, now() + interval '10 days', 'Asia/Kolkata'));
insert into t values ('few', public.api_create_circle('00000000-0000-0000-0000-000000000307', 'Few', 1, now() + interval '10 days', 'Asia/Kolkata'));
select public.api_join_circle(('00000000-0000-0000-0000-0000000003' || lpad(i::text, 2, '0'))::uuid, (select v->>'invite_code' from t where k = 'due'), 'Person ' || i)
from generate_series(8, 9) i;
reset role;
update hearth.circles set draw_at = now() - interval '1 minute' where id in (select (v->>'id')::uuid from t where k in ('due', 'few'));
set role service_role;
insert into t values ('run', public.api_draw_due());
select pg_temp.ok((select (v->>'drawn')::int = 1 and (v->>'waiting')::int = 1 from t where k = 'run'), 'the timer draws one circle and waits on the other');
select pg_temp.ok((select public.api_my_circle('00000000-0000-0000-0000-000000000307', (v->>'id')::uuid) ->> 'draw_waiting' = 'not_enough_people' from t where k = 'few'), 'the organizer is told why it''s waiting');
select pg_temp.ok((select (public.api_draw_due() ->> 'drawn')::int = 0), 'nothing is drawn twice');
reset role;
select pg_temp.ok(not has_function_privilege('anon', 'public.api_draw_due()', 'execute') and not has_function_privilege('authenticated', 'public.api_my_missions(uuid)', 'execute'), 'only the Worker can draw or read missions');

\echo 'all 0003 tests passed'
