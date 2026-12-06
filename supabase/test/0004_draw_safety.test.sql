-- Deep tests for the draw: fairness, a full-size circle, the timer, and the safety rules in 0004.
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
create function pg_temp.uid(i int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-0000004' || lpad(i::text, 5, '0'))::uuid $$;

-- ── fairness: over many draws, everyone is equally likely to get anyone ──
do $$
declare
  counts int[]; r int; nxt int[]; i int; lo int; hi int;
begin
  -- 6 people, 1 gift: person 1 gives to each of the other 5 about 1/5 of the time
  counts := array_fill(0, array[6]);
  for r in 1..3000 loop
    nxt := hearth.draw_rings(6, 1);
    counts[nxt[1]] := counts[nxt[1]] + 1;
  end loop;
  for i in 2..6 loop
    if counts[i] not between 510 and 690 then raise exception 'FAIL unfair 6/1: % gets person % % times of 3000', 1, i, counts[i]; end if;
  end loop;
  -- 7 people, 3 gifts: person 1's three giftees are each of the other 6 about half the time
  counts := array_fill(0, array[7]);
  for r in 1..2000 loop
    nxt := hearth.draw_rings(7, 3);
    counts[nxt[1]] := counts[nxt[1]] + 1;
    counts[nxt[8]] := counts[nxt[8]] + 1;
    counts[nxt[15]] := counts[nxt[15]] + 1;
  end loop;
  for i in 2..7 loop
    if counts[i] not between 850 and 1150 then raise exception 'FAIL unfair 7/3: person % picked % times of 2000', i, counts[i]; end if;
  end loop;
end $$;
select pg_temp.ok(hearth.draw_rings(80, 2) <> hearth.draw_rings(80, 2), 'two draws come out differently');

-- ── a full-size circle through the real tables: 2,000 people, 3 gifts each ──
insert into auth.users select pg_temp.uid(i), 'big' || i || '@example.com' from generate_series(1, 2000) i;
insert into hearth.profiles (id, email, name) select pg_temp.uid(i), 'big' || i || '@example.com', 'Big ' || i from generate_series(1, 2000) i;
set role service_role;
create temp table t (k text primary key, v jsonb);
grant all on t to service_role;
insert into t values ('big', public.api_create_circle(pg_temp.uid(1), 'Whole company', 3, now() + interval '9 days', 'Europe/London'));
reset role;
insert into hearth.members (circle_id, profile_id, display_name)
select (select (v->>'id')::uuid from t where k = 'big'), pg_temp.uid(i), 'Big ' || i from generate_series(2, 2000) i;
set role service_role;
do $$
declare t0 timestamptz := clock_timestamp(); ms int;
begin
  perform public.api_draw_now(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'big'));
  ms := extract(epoch from clock_timestamp() - t0) * 1000;
  raise notice 'drew 2,000 people × 3 gifts in % ms', ms;
  if ms > 15000 then raise exception 'FAIL the big draw took % ms', ms; end if;
end $$;
reset role;
select pg_temp.ok((select count(*) = 6000 from hearth.assignments where circle_id = (select (v->>'id')::uuid from t where k = 'big')), '6,000 missions for 2,000 people');

-- ── the safety rules (0004) ──
-- after the draw, nobody can slip in or out, and settings stay locked, even by going around the API
select pg_temp.expect_error(format($q$insert into hearth.members (circle_id, profile_id, display_name) values (%L, %L, 'Sneaky')$q$,
       (select v->>'id' from t where k = 'big'), pg_temp.uid(1999)), 'circle_drawn', 'nobody slips into a drawn circle');
select pg_temp.expect_error(format($q$delete from hearth.members where circle_id = %L and profile_id = %L$q$,
       (select v->>'id' from t where k = 'big'), pg_temp.uid(5)), 'circle_drawn', 'nobody slips out of a drawn circle (their loop would break)');
select pg_temp.expect_error(format($q$update hearth.circles set gifts_per_person = 1 where id = %L$q$,
       (select v->>'id' from t where k = 'big')), 'circle_drawn', 'gifts each can''t change after the draw');
update hearth.circles set invite_code = 'snowy-owl-1234' where id = (select (v->>'id')::uuid from t where k = 'big');
select pg_temp.ok(exists (select 1 from hearth.circles where invite_code = 'snowy-owl-1234'), 'a new invite link is still fine after the draw');
-- deleting an account still works (that person's loops get repaired in a later step)
delete from auth.users where id = pg_temp.uid(7);
select pg_temp.ok(not exists (select 1 from hearth.members where profile_id = pg_temp.uid(7)), 'an account can still be deleted after the draw');
-- deleting a drawn circle takes everything with it
set role service_role;
select public.api_delete_circle(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'big'));
reset role;
select pg_temp.ok(not exists (select 1 from hearth.assignments where circle_id = (select (v->>'id')::uuid from t where k = 'big')), 'deleting a drawn circle deletes its missions');

-- ── same names ──
set role service_role;
insert into t values ('names', public.api_create_circle(pg_temp.uid(10), 'Names', 1, now() + interval '9 days', 'Asia/Kolkata'));
select public.api_join_circle(pg_temp.uid(11), (select v->>'invite_code' from t where k = 'names'), 'Riya');
select pg_temp.expect_error(format($q$select public.api_join_circle(%L, %L, '  riya ')$q$, pg_temp.uid(12), (select v->>'invite_code' from t where k = 'names')),
       'name_taken', 'two Riyas in one circle (any case, any spaces)');
select pg_temp.ok((public.api_join_circle(pg_temp.uid(12), (select v->>'invite_code' from t where k = 'names'), 'Riya K') ->> 'joined')::boolean, 'Riya K is fine');
select pg_temp.ok((public.api_join_circle(pg_temp.uid(11), (select v->>'invite_code' from t where k = 'names'), 'Riya', 'new wish') -> 'me' ->> 'wish') = 'new wish', 'Riya can still save her own answers');

-- ── the timer never gets stuck behind circles that are waiting for people ──
insert into t select 'wait' || i, public.api_create_circle(pg_temp.uid(100 + i), 'Waiting ' || i, 1, now() + interval '9 days', 'Asia/Kolkata') from generate_series(1, 30) i;
insert into t values ('ready', public.api_create_circle(pg_temp.uid(200), 'Ready', 1, now() + interval '9 days', 'Asia/Kolkata'));
select public.api_join_circle(pg_temp.uid(200 + i), (select v->>'invite_code' from t where k = 'ready'), 'Pal ' || i) from generate_series(1, 2) i;
reset role;
update hearth.circles set draw_at = now() - interval '2 days' where name like 'Waiting %';
update hearth.circles set draw_at = now() - interval '1 minute' where name = 'Ready';
set role service_role;
insert into t values ('run', public.api_draw_due());
select pg_temp.ok((select (v->>'drawn')::int = 1 and (v->>'waiting')::int >= 30 from t where k = 'run'), 'a ready circle draws even with 30 older ones waiting');
select pg_temp.ok((select public.api_my_circle(pg_temp.uid(101), (v->>'id')::uuid) ->> 'draw_waiting' = 'not_enough_people' from t where k = 'wait1'), 'the waiting ones are told why');
-- someone joins a waiting circle: it draws on the next run
select public.api_join_circle(pg_temp.uid(300 + i), (select v->>'invite_code' from t where k = 'wait1'), 'Late ' || i) from generate_series(1, 2) i;
select pg_temp.ok((public.api_draw_due() ->> 'drawn')::int = 1, 'a waiting circle draws once enough people join');
select pg_temp.ok((select public.api_my_circle(pg_temp.uid(101), (v->>'id')::uuid) -> 'circle' ->> 'status' = 'drawn'
                   and public.api_my_circle(pg_temp.uid(101), (v->>'id')::uuid) ->> 'draw_waiting' is null from t where k = 'wait1'), 'and the waiting note clears');
reset role;

\echo 'all 0004 tests passed'
