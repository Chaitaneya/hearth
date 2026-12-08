-- Tests for 0007: the reveal (who was my Santa), its timer, "Reveal now", and what closes after the exchange.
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
create function pg_temp.uid(i int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-0000008' || lpad(i::text, 5, '0'))::uuid $$;
-- this person's entry from api_my_missions for one circle
create function pg_temp.entry(p int, c uuid) returns jsonb language sql as $$
  select x from jsonb_array_elements(public.api_my_missions(pg_temp.uid(p))) x where (x->'circle'->>'id')::uuid = c
$$;
-- what the reveal should say for this person, worked out straight from the table (the truth to compare against)
create function pg_temp.truth(p int, c uuid) returns jsonb language sql security definer as $$
  select coalesce(jsonb_agg(
           case when x.reveal_style = 'everyone' or (me.reveal_ok is true and s.reveal_ok is true)
                then jsonb_build_object('loop', a.loop, 'name', s.display_name)
                else jsonb_build_object('loop', a.loop, 'hidden', true) end order by a.loop), '[]')
  from hearth.assignments a
  join hearth.circles x on x.id = a.circle_id
  join hearth.members s on s.circle_id = a.circle_id and s.profile_id = a.santa_id
  join hearth.members me on me.circle_id = a.circle_id and me.profile_id = a.giftee_id
  where a.circle_id = c and a.giftee_id = pg_temp.uid(p)
$$;

insert into auth.users select pg_temp.uid(i), 'rv' || i || '@example.com' from generate_series(1, 60) i;
set role service_role;
select public.api_me(pg_temp.uid(i), 'rv' || i || '@example.com', 'Rv ' || i) from generate_series(1, 60) i;
create temp table t (k text primary key, v jsonb);
select public.api_reveal_due();   -- circles left over from earlier test files, so the counts below are only ours

-- ── everyone finds out (1 gift, 6 people) ──
insert into t values ('e', public.api_create_circle(pg_temp.uid(1), 'Everyone', 1, now() + interval '9 days', 'Asia/Kolkata'));
select public.api_join_circle(pg_temp.uid(i), (select v->>'invite_code' from t where k = 'e'), 'Eve ' || i) from generate_series(2, 6) i;
select pg_temp.expect_error($q$select public.api_reveal_now(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'e'))$q$, 'not_drawn', 'no reveal before the draw');
select public.api_draw_now(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'e'));
select pg_temp.ok((select not (pg_temp.entry(i, (v->>'id')::uuid) ? 'santas') from t where k = 'e'), 'before the reveal: no santas at all (person ' || i || ')') from generate_series(1, 6) i;
select pg_temp.ok((public.api_reveal_due() ->> 'revealed')::int = 0, 'the timer leaves circles whose exchange is still ahead');
select pg_temp.ok((select (pg_temp.entry(2, (v->>'id')::uuid) -> 'circle' ->> 'status') = 'drawn' from t where k = 'e'), 'still drawn');
select pg_temp.expect_error($q$select public.api_reveal_now(pg_temp.uid(2), (select (v->>'id')::uuid from t where k = 'e'))$q$, 'not_organizer', 'only the organizer reveals early');
insert into t values ('e-rev', public.api_reveal_now(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'e')));
select pg_temp.ok((select v->>'status' = 'revealed' and (v->>'revealed_at')::timestamptz <= now() from t where k = 'e-rev'), 'Reveal now reveals, and says when');
select pg_temp.expect_error($q$select public.api_reveal_now(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'e'))$q$, 'already_revealed', 'revealing twice says so');
select pg_temp.ok((select pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' = pg_temp.truth(i, (v->>'id')::uuid)
                          and jsonb_array_length(pg_temp.entry(i, (v->>'id')::uuid) -> 'santas') = 1
                          and pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' -> 0 ? 'name'
                   from t where k = 'e'), 'everyone: person ' || i || ' sees exactly their own Santa') from generate_series(1, 6) i;
select pg_temp.ok((select count(distinct pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' -> 0 ->> 'name') = 6 from t cross join generate_series(1, 6) i where k = 'e'),
                  'six people, six different Santas');
select pg_temp.ok((select not (pg_temp.entry(i, (v->>'id')::uuid) ->> 'chose_mystery')::boolean from t where k = 'e'), 'nobody chose a mystery in an everyone circle') from generate_series(1, 6) i;
select pg_temp.ok((select jsonb_array_length(pg_temp.entry(1, (v->>'id')::uuid) -> 'missions') = 1 from t where k = 'e'), 'missions are still there after the reveal');
reset role;
select pg_temp.ok((select bool_and(not (pg_temp.entry(i, (t.v->>'id')::uuid)::text like '%"' || g.display_name || '"%'))
                   from t join hearth.members g on g.circle_id = (t.v->>'id')::uuid
                   where t.k = 'e' and g.profile_id <> pg_temp.uid(i)
                     and g.profile_id <> pg_temp.uid(1)   -- the organizer's name is on the circle card for everyone
                     and g.profile_id not in (select giftee_id from hearth.assignments where circle_id = (t.v->>'id')::uuid and santa_id = pg_temp.uid(i))
                     and g.profile_id not in (select santa_id from hearth.assignments where circle_id = (t.v->>'id')::uuid and giftee_id = pg_temp.uid(i))),
                  'nobody sees the whole list: person ' || i || ' sees only their giftee and their own Santa') from generate_series(1, 6) i;
set role service_role;

-- after the reveal: nothing to leave, nobody removed, nobody new; saving your answers still works
select pg_temp.expect_error($q$select public.api_leave_circle(pg_temp.uid(3), (select (v->>'id')::uuid from t where k = 'e'))$q$, 'exchange_over', 'no leaving after the reveal');
select pg_temp.expect_error($q$select public.api_remove_member(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'e'), pg_temp.uid(3))$q$, 'exchange_over', 'no removing after the reveal');
select pg_temp.expect_error($q$select public.api_join_circle(pg_temp.uid(7), (select v->>'invite_code' from t where k = 'e'), 'Too late')$q$, 'circle_drawn', 'no joining after the reveal');
select pg_temp.expect_error($q$select public.api_draw_now(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'e'), true)$q$, 'already_drawn', 'no drawing again after the reveal');
select pg_temp.ok((select (public.api_join_circle(pg_temp.uid(3), v->>'invite_code', 'Eve 3', 'new wish') ->> 'joined') = 'false' from t where k = 'e'), 'members can still save their answers');
select pg_temp.ok((select pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' = pg_temp.truth(i, (v->>'id')::uuid) from t where k = 'e'), 'still right after edits') from generate_series(1, 6) i;
select pg_temp.ok((select jsonb_array_length(public.api_me(pg_temp.uid(2), 'rv2@example.com') -> 'circles') = 1), 'revealed circles stay on your list');

-- ── only if both say yes (1 gift, 8 people, a mix of yes / no / never asked) ──
insert into t values ('b', public.api_create_circle(pg_temp.uid(10), 'Both', 1, now() + interval '9 days', 'Asia/Kolkata', null, null, null, 'both_agree'));
select public.api_join_circle(pg_temp.uid(10), (select v->>'invite_code' from t where k = 'b'), 'Bo 10', p_reveal_ok => true);
select public.api_join_circle(pg_temp.uid(i), (select v->>'invite_code' from t where k = 'b'), 'Bo ' || i,
                              p_reveal_ok => case i % 3 when 0 then true when 1 then false else null end) from generate_series(11, 17) i;
select public.api_draw_now(pg_temp.uid(10), (select (v->>'id')::uuid from t where k = 'b'));
select public.api_reveal_now(pg_temp.uid(10), (select (v->>'id')::uuid from t where k = 'b'));
select pg_temp.ok((select pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' = pg_temp.truth(i, (v->>'id')::uuid) from t where k = 'b'),
                  'both say yes: person ' || i || ' sees exactly what both answers allow') from generate_series(10, 17) i;
select pg_temp.ok((select (pg_temp.entry(i, (v->>'id')::uuid) ->> 'chose_mystery')::boolean = (i % 3 <> 0 and i <> 10) from t where k = 'b'),
                  'chose_mystery is your own answer (person ' || i || ')') from generate_series(10, 17) i;
select pg_temp.ok((select not (pg_temp.entry(i, (v->>'id')::uuid)::text like '%reveal_ok%') from t where k = 'b'), 'nobody is told who said no') from generate_series(10, 17) i;
-- force a known pair: make everyone say yes, then each person sees a name
reset role;
update hearth.members set reveal_ok = true where circle_id = (select (v->>'id')::uuid from t where k = 'b');
set role service_role;
select pg_temp.ok((select pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' -> 0 ? 'name' from t where k = 'b'), 'all yes: everyone sees a name') from generate_series(10, 17) i;
-- one person changes their mind to no (saving answers after the reveal): their Santa and giftee both go quiet
select public.api_join_circle(pg_temp.uid(12), (select v->>'invite_code' from t where k = 'b'), 'Bo 12', p_reveal_ok => false);
select pg_temp.ok((select pg_temp.entry(12, (v->>'id')::uuid) -> 'santas' -> 0 ? 'hidden' from t where k = 'b'), 'saying no hides your Santa from you');
reset role;
select pg_temp.ok((select pg_temp.entry(g.giftee_n, (t.v->>'id')::uuid) -> 'santas' -> 0 ? 'hidden'
                   from t, lateral (select right(a.giftee_id::text, 2)::int as giftee_n from hearth.assignments a
                                    where a.circle_id = (t.v->>'id')::uuid and a.santa_id = pg_temp.uid(12)) g
                   where t.k = 'b'), '…and hides you from your giftee');
set role service_role;
select pg_temp.ok((select count(*) = 6 from t, generate_series(10, 17) i where t.k = 'b' and pg_temp.entry(i, (t.v->>'id')::uuid) -> 'santas' -> 0 ? 'name'),
                  'the other six still see their Santas');

-- ── 2 gifts each: one Santa per loop ──
insert into t values ('g', public.api_create_circle(pg_temp.uid(20), 'Two gifts', 2, now() + interval '9 days', 'Asia/Kolkata'));
select public.api_join_circle(pg_temp.uid(i), (select v->>'invite_code' from t where k = 'g'), 'Gi ' || i) from generate_series(21, 26) i;
select public.api_draw_now(pg_temp.uid(20), (select (v->>'id')::uuid from t where k = 'g'));
select public.api_reveal_now(pg_temp.uid(20), (select (v->>'id')::uuid from t where k = 'g'));
select pg_temp.ok((select pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' = pg_temp.truth(i, (v->>'id')::uuid)
                          and jsonb_path_query_array(pg_temp.entry(i, (v->>'id')::uuid) -> 'santas', '$[*].loop') = '[1, 2]'
                          and pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' -> 0 ->> 'name' <> pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' -> 1 ->> 'name'
                   from t where k = 'g'), '2 gifts: person ' || i || ' sees two different Santas, one per loop') from generate_series(20, 26) i;

-- ── the timer ──
-- a circle whose exchange has passed (set up by hand: the API won't take dates in the past)
insert into t values ('p', public.api_create_circle(pg_temp.uid(30), 'Past', 1, now() + interval '9 days', 'Asia/Kolkata'));
select public.api_join_circle(pg_temp.uid(i), (select v->>'invite_code' from t where k = 'p'), 'Pa ' || i) from generate_series(31, 34) i;
-- …and an open one whose exchange passed without enough people: the timer never reveals an undrawn circle
insert into t values ('o', public.api_create_circle(pg_temp.uid(35), 'Never drawn', 1, now() + interval '9 days', 'Asia/Kolkata'));
reset role;
update hearth.circles set draw_at = now() - interval '3 days', exchange_at = now() - interval '1 minute'
where id in (select (v->>'id')::uuid from t where k in ('p', 'o'));
set role service_role;
select public.api_draw_now(pg_temp.uid(30), (select (v->>'id')::uuid from t where k = 'p'));
-- the few minutes between the exchange time and the timer: already too late to leave or be removed, or to join late
select pg_temp.expect_error($q$select public.api_leave_circle(pg_temp.uid(31), (select (v->>'id')::uuid from t where k = 'p'))$q$, 'exchange_over', 'no leaving once the exchange time has passed');
select pg_temp.expect_error($q$select public.api_remove_member(pg_temp.uid(30), (select (v->>'id')::uuid from t where k = 'p'), pg_temp.uid(31))$q$, 'exchange_over', 'no removing once the exchange time has passed');
select pg_temp.expect_error($q$select public.api_join_circle(pg_temp.uid(36), (select v->>'invite_code' from t where k = 'p'), 'Late')$q$, 'circle_drawn', 'no late joins once the exchange time has passed');
select pg_temp.ok((public.api_reveal_due() ->> 'revealed')::int = 1, 'the timer reveals the circle whose exchange has come');
select pg_temp.ok((public.api_reveal_due() ->> 'revealed')::int = 0, 'and only once');
reset role;
select pg_temp.ok((select status = 'revealed' and revealed_at is not null from hearth.circles where id = (select (v->>'id')::uuid from t where k = 'p')), 'it is revealed');
select pg_temp.ok((select status = 'open' from hearth.circles where id = (select (v->>'id')::uuid from t where k = 'o')), 'an undrawn circle is never revealed');
set role service_role;
select pg_temp.ok((select pg_temp.entry(i, (v->>'id')::uuid) -> 'santas' = pg_temp.truth(i, (v->>'id')::uuid) from t where k = 'p'), 'timer reveal: person ' || i || ' sees their Santa') from generate_series(30, 34) i;

-- ── on the Mac ──
select public.api_connect_start(pg_temp.uid(2), pg_temp.h('RVCODE01'));
select public.api_connect_finish(pg_temp.h('RVCODE01'), pg_temp.h('rv-token-2'));
insert into t values ('sync', public.api_device_sync(pg_temp.h('rv-token-2')));
select pg_temp.ok((select (x -> 'santas') = pg_temp.truth(2, (x->'circle'->>'id')::uuid) and x -> 'circle' ->> 'revealed_at' is not null
                   from t, jsonb_array_elements(t.v -> 'missions') x where t.k = 'sync'), 'the Mac gets the reveal with its sync');

-- ── a Santa who deletes their account after the reveal: their giftee just has one fewer name ──
reset role;
delete from auth.users where id = (select santa_id from hearth.assignments where circle_id = (select (v->>'id')::uuid from t where k = 'e') and giftee_id = pg_temp.uid(2));
set role service_role;
select pg_temp.ok((select jsonb_array_length(pg_temp.entry(2, (v->>'id')::uuid) -> 'santas') = 0 from t where k = 'e'), 'a deleted Santa disappears quietly');

reset role;
\o
\echo 'all 0007 tests passed'
