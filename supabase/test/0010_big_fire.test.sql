-- Tests for 0010: the Big Fire (leaving a wish, the AI check, 2 a day per Mac, reports, the end of the season).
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
create function pg_temp.uid(i int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-0000010' || lpad(i::text, 5, '0'))::uuid $$;
create function pg_temp.wid(i int) returns uuid language sql as $$ select (public.api_fire_me(pg_temp.uid(i))->'wish'->>'id')::uuid $$;
create function pg_temp.leave(i int, w text default null) returns jsonb language sql as $$
  select public.api_fire_save(pg_temp.uid(i), 'Fi' || i, 'Pune, India', coalesce(w, 'a quiet morning ' || i), null, true) $$;

insert into auth.users select pg_temp.uid(i), 'fi' || i || '@example.com' from generate_series(1, 9) i;
set role service_role;
select public.api_me(pg_temp.uid(i), 'fi' || i || '@example.com', 'Fi ' || i) from generate_series(1, 9) i;

-- ── leaving a wish ──
select pg_temp.ok(public.api_fire_me(pg_temp.uid(1))->'wish' = 'null'::jsonb, 'no wish yet');
select pg_temp.expect_error($q$select public.api_fire_save(pg_temp.uid(1), 'Fi', 'Pune', 'snow', null, false)$q$, 'fire_too_young', 'age');
select pg_temp.expect_error($q$select public.api_fire_save(pg_temp.uid(1), 'Fi', 'Pune', 'snow', null, null)$q$, 'fire_too_young', 'age not said');
select pg_temp.expect_error($q$select public.api_fire_save(pg_temp.uid(1), '  ', 'Pune', 'snow', null, true)$q$, 'fire_name_required', 'name');
select pg_temp.expect_error($q$select public.api_fire_save(pg_temp.uid(1), 'Fi', null, 'snow', null, true)$q$, 'fire_place_required', 'place');
select pg_temp.expect_error($q$select public.api_fire_save(pg_temp.uid(1), 'Fi', 'Pune', ' ', null, true)$q$, 'fire_wish_required', 'wish');
select pg_temp.expect_error($q$select public.api_fire_save(pg_temp.uid(1), 'Fi', 'Pune', repeat('x', 141), null, true)$q$, '22001', 'long wish');
select pg_temp.expect_error($q$select public.api_fire_save(pg_temp.uid(1), 'Fi', 'Pune', 'snow', repeat('x', 101), true)$q$, '22001', 'long note');
select pg_temp.expect_error($q$select public.api_fire_save(gen_random_uuid(), 'Fi', 'Pune', 'snow', null, true)$q$, 'no_profile', 'nobody');
select pg_temp.leave(1);
select pg_temp.ok(public.api_fire_me(pg_temp.uid(1))->'wish'->>'status' = 'pending', 'waits for the check');
select pg_temp.ok((public.api_me(pg_temp.uid(1), 'fi1@example.com')->>'bigfire')::boolean, 'api_me knows');

-- ── nobody sees it before the check ──
select pg_temp.ok(public.api_fire_gifts(pg_temp.h('mac-a'))->'wishes' = '[]'::jsonb, 'unchecked wishes stay put');
select pg_temp.ok(jsonb_array_length(public.api_fire_due()->'waiting') = 0, 'just asked, so the 5-minute job waits');
reset role;
update hearth.bigfire_wishes set tried_at = now() - interval '5 minutes';
set role service_role;
create temp table due as select public.api_fire_due() v;
select pg_temp.ok(jsonb_array_length((select v from due)->'waiting') = 1, 'then hands it out');
select pg_temp.ok(jsonb_array_length(public.api_fire_due()->'waiting') = 0, 'once');
select pg_temp.ok(not (public.api_fire_checked(pg_temp.wid(1), null)->>'moved')::boolean, 'no answer moves nothing');
select pg_temp.ok((public.api_fire_checked(pg_temp.wid(1), true)->>'moved')::boolean, 'safe');
select pg_temp.ok(not (public.api_fire_checked(pg_temp.wid(1), false, 'S1')->>'moved')::boolean, 'a late second answer changes nothing');

-- ── the check says no ──
select pg_temp.leave(2);
select public.api_fire_checked(pg_temp.wid(2), false, 'S11');
select pg_temp.ok((select w->>'status' = 'held' and w->>'held_why' = 'check' and w->>'held_code' = 'S11'
                   from (select public.api_fire_me(pg_temp.uid(2))->'wish' w) x), 'held, and why');
select pg_temp.leave(2, 'a kinder year');
select pg_temp.ok(public.api_fire_me(pg_temp.uid(2))->'wish'->>'status' = 'pending', 'new words get a new check');

-- ── changing a wish ──
create temp table ids as select pg_temp.wid(1) as before;
select pg_temp.leave(1);
select pg_temp.ok(pg_temp.wid(1) = (select before from ids), 'the same words: nothing changes');
select pg_temp.leave(1, 'a better morning');
select pg_temp.ok(pg_temp.wid(1) <> (select before from ids), 'new words, new id');
select pg_temp.ok(public.api_fire_me(pg_temp.uid(1))->'wish'->>'status' = 'pending', 'and a new check');
select pg_temp.ok(public.api_fire_gifts(pg_temp.h('mac-a'), array[(select before from ids)])->'gone' = to_jsonb(array[(select before from ids)]), 'the old words leave the Macs');
select public.api_fire_checked(pg_temp.wid(1), true);

-- ── two a day, never the same one twice ──
select public.api_fire_checked(pg_temp.wid(2), true);
select pg_temp.leave(i) from generate_series(3, 5) i;
select public.api_fire_checked(pg_temp.wid(i), true) from generate_series(3, 5) i;
create temp table got as select public.api_fire_gifts(pg_temp.h('mac-a')) v;
select pg_temp.ok(jsonb_array_length((select v from got)->'wishes') = 2, 'two today');
select pg_temp.ok((select (v->'wishes'->0) ?& array['id', 'name', 'place', 'wish', 'note'] and (select count(*) from jsonb_object_keys(v->'wishes'->0)) = 5 from got),
                  'only the five things a stranger may see');
select pg_temp.ok(jsonb_array_length(public.api_fire_gifts(pg_temp.h('mac-a'))->'wishes') = 0, 'and no more today');
reset role;
update hearth.fire_macs set day = day - 1;
set role service_role;
insert into got select public.api_fire_gifts(pg_temp.h('mac-a'));
reset role; update hearth.fire_macs set day = day - 1; set role service_role;
insert into got select public.api_fire_gifts(pg_temp.h('mac-a'));
reset role; update hearth.fire_macs set day = day - 1; set role service_role;
insert into got select public.api_fire_gifts(pg_temp.h('mac-a'));
select pg_temp.ok((select count(*) = 5 and count(distinct w->>'id') = 5 from got, jsonb_array_elements(v->'wishes') w), 'all five, each once, then none');
select pg_temp.ok((select bool_and((public.api_fire_me(pg_temp.uid(i))->'wish'->>'reached')::int = 1) from generate_series(1, 5) i), 'each has reached one Mac');
-- a new wish has travelled least, so the next Mac gets it first
select pg_temp.leave(6); select public.api_fire_checked(pg_temp.wid(6), true);
select pg_temp.ok((select bool_or(w->>'id' = pg_temp.wid(6)::text) from jsonb_array_elements(public.api_fire_gifts(pg_temp.h('mac-b'))->'wishes') w), 'least travelled first');

-- ── a deleted wish doesn't make room for a third ──
create temp table third as select public.api_fire_gifts(pg_temp.h('mac-t')) v;
select public.api_fire_delete(pg_temp.uid(i)) from generate_series(1, 6) i
where pg_temp.wid(i) = (select (v->'wishes'->0->>'id')::uuid from third);
select pg_temp.ok(jsonb_array_length((select v from third)->'wishes') = 2 and public.api_fire_gifts(pg_temp.h('mac-t'))->'wishes' = '[]'::jsonb, 'still two a day');

-- ── a connected Mac never brings your own ──
select public.api_connect_start(pg_temp.uid(7), pg_temp.h('FIRECODE'));
select public.api_connect_finish(pg_temp.h('FIRECODE'), pg_temp.h('seven-key'), 'Mac');
select public.api_fire_delete(pg_temp.uid(i)) from generate_series(1, 6) i;
select pg_temp.leave(7); select public.api_fire_checked(pg_temp.wid(7), true);
select pg_temp.ok(public.api_fire_gifts(pg_temp.h('mac-7'), '{}', pg_temp.h('seven-key'))->'wishes' = '[]'::jsonb, 'not your own');
select pg_temp.ok(jsonb_array_length(public.api_fire_gifts(pg_temp.h('mac-7'), '{}', pg_temp.h('no-such-key'))->'wishes') = 1, 'an unknown key is just a Mac');

-- ── reports ──
select pg_temp.expect_error($q$select public.api_fire_report(pg_temp.h('mac-b'), pg_temp.wid(7))$q$, 'not_found', 'only what this Mac was given');
select pg_temp.expect_error($q$select public.api_fire_report(pg_temp.h('nobody'), pg_temp.wid(7))$q$, 'not_found', 'only a Mac we know');
select public.api_fire_report(pg_temp.h('mac-7'), pg_temp.wid(7));
select public.api_fire_report(pg_temp.h('mac-7'), pg_temp.wid(7));
select pg_temp.ok((select w->>'status' = 'held' and w->>'held_why' = 'report' from (select public.api_fire_me(pg_temp.uid(7))->'wish' w) x), 'gone at once');
select pg_temp.ok(public.api_fire_gifts(pg_temp.h('mac-c'), array[pg_temp.wid(7)])->'gone' = to_jsonb(array[pg_temp.wid(7)]), 'and from other Macs');
select pg_temp.expect_error($q$select pg_temp.leave(7, 'something new')$q$, 'fire_held', 'the writer waits for a person');
select public.api_fire_delete(pg_temp.uid(7));
select pg_temp.expect_error($q$select pg_temp.leave(7, 'something new')$q$, 'fire_held', 'deleting it doesn''t get around that');
reset role;
select pg_temp.ok((select count(*) = 1 from hearth.reports where kind = 'bigfire_wish'), 'one report kept');

-- ── limits ──
set role service_role;
select pg_temp.leave(8, 'try ' || i) from generate_series(1, 8) i;
select pg_temp.expect_error($q$select pg_temp.leave(8, 'try 9')$q$, 'slow_down', '8 changes a day');
select public.api_fire_gifts(pg_temp.h('flood' || i), '{}', null, 'one-address') from generate_series(1, 60) i;
select pg_temp.expect_error($q$select public.api_fire_gifts(pg_temp.h('flood61'), '{}', null, 'one-address')$q$, 'slow_down', '60 new Macs a day from one address');
select public.api_fire_gifts(pg_temp.h('flood1'), '{}', null, 'one-address');           -- one it knows is fine

-- ── the pause switch ──
select pg_temp.leave(9); select public.api_fire_checked(pg_temp.wid(9), true);
reset role; update hearth.flags set enabled = true where key = 'bigfire_paused'; set role service_role;
select pg_temp.expect_error($q$select pg_temp.leave(3)$q$, 'fire_paused', 'no new wishes');
select pg_temp.ok((select v->'wishes' = '[]'::jsonb and v->'gone' = to_jsonb(array[pg_temp.wid(9)])
                   from (select public.api_fire_gifts(pg_temp.h('mac-p'), array[pg_temp.wid(9)]) v) x), 'and every Mac lets go');
reset role; update hearth.flags set enabled = false where key = 'bigfire_paused'; set role service_role;

-- ── the end of the season ──
select pg_temp.ok((public.api_fire_due()->>'deleted')::int = 0, 'nothing is deleted before the end');
select pg_temp.ok(public.api_fire_me(pg_temp.uid(9))->'wish' <> 'null'::jsonb, 'still there');
reset role; update hearth.flags set value = to_jsonb((now() - interval '1 minute')::text) where key = 'season_ends'; set role service_role;
select pg_temp.expect_error($q$select pg_temp.leave(3)$q$, 'fire_closed', 'closed');
select pg_temp.ok((public.api_fire_due()->>'deleted')::int = 2, 'every wish deleted');
reset role;
select pg_temp.ok((select (select count(*) from hearth.bigfire_wishes) + (select count(*) from hearth.fire_macs) + (select count(*) from hearth.fire_deliveries)
                          + (select count(*) from hearth.reports where kind = 'bigfire_wish') = 0), 'nothing of the fire is left');
select pg_temp.ok((select count(*) >= 9 from hearth.profiles), 'and nothing else is touched');
update hearth.flags set value = '"2027-01-15T00:00:00Z"' where key = 'season_ends';

-- ── locked ──
set role authenticated;
select pg_temp.expect_error($q$select public.api_fire_gifts('00')$q$, '42501', 'only the Worker');
select pg_temp.expect_error($q$select * from hearth.fire_macs$q$, '42501', 'no reading tables');
reset role;
\o
\echo all 0010 tests passed
