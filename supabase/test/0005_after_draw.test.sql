-- Tests for 0005: leaving after the draw mends the loops, latecomers slot in, accounts can still be deleted.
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
create function pg_temp.uid(i int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-0000006' || lpad(i::text, 5, '0'))::uuid $$;

insert into auth.users select pg_temp.uid(i), 'm' || i || '@example.com' from generate_series(1, 400) i;
insert into hearth.profiles (id, email, name) select pg_temp.uid(i), 'm' || i || '@example.com', 'M' || i from generate_series(1, 400) i;

/** A drawn circle of n people (ids from `first`) with g gifts each; some missions already opened. */
create function pg_temp.drawn(first int, n int, g int, opened_share float) returns uuid language plpgsql as $$
declare c hearth.circles;
begin
  insert into hearth.circles (name, organizer_id, invite_code, gifts_per_person, exchange_at, timezone, draw_at)
  values ('Stress', pg_temp.uid(first), hearth.new_invite_code(), g, now() + interval '9 days', 'UTC', now() + interval '6 days')
  returning * into c;
  insert into hearth.members (circle_id, profile_id, display_name) select c.id, pg_temp.uid(i), 'M' || i from generate_series(first, first + n - 1) i;
  perform hearth.draw_circle(c);
  update hearth.assignments set opened_at = now() where circle_id = c.id and random() < opened_share;
  return c.id;
end $$;

-- ── leaving after the draw, over and over, on many circle shapes ──
do $$
declare
  shape int[]; cid uuid; who uuid; n int; g int; before int; changed int; k int; opened_kept boolean;
  base int := 1;
begin
  foreach shape slice 1 in array array[[4,1],[5,1],[9,1],[30,1],[6,2],[8,2],[20,2],[8,3],[12,3],[40,3]] loop
    n := shape[1]; g := shape[2];
    for k in 1..3 loop
      cid := pg_temp.drawn(base, n, g, 0.5);
      -- people leave one at a time until the circle is as small as it can be
      while (select count(*) from hearth.members where circle_id = cid) - 1 >= 2 * g + 1 loop
        select profile_id into who from hearth.members where circle_id = cid order by random() limit 1;
        create temp table snap on commit drop as select * from hearth.assignments where circle_id = cid;
        perform 1 from hearth.circles where id = cid for update;
        perform hearth.mend_out(cid, who);   -- checks every rule itself; raises if broken
        -- only a few missions changed: per loop, the leaver's Santa (and at most one trade partner)
        -- (tiny circles with 2–3 gifts may need a redraw that keeps opened missions; bigger ones never should)
        select count(*) into changed from hearth.assignments a join snap s using (circle_id, loop, santa_id) where a.giftee_id <> s.giftee_id;
        if changed > 2 * g and (select count(*) from snap) / g >= 6 * g + 2 then
          raise exception 'FAIL leaving changed % missions (n=%, g=%)', changed, (select count(*) from snap) / g, g;
        end if;
        -- everyone whose mission didn't change keeps "opened"
        select bool_and(a.opened_at is not distinct from s.opened_at) into opened_kept
        from hearth.assignments a join snap s using (circle_id, loop, santa_id) where a.giftee_id = s.giftee_id;
        if opened_kept is false then raise exception 'FAIL an unchanged mission lost its opened mark'; end if;
        drop table snap;
      end loop;
      -- one more would make it too small to keep the rules
      select profile_id into who from hearth.members where circle_id = cid limit 1;
      begin
        perform hearth.mend_out(cid, who);
        raise exception 'FAIL a circle shrank below % people', 2 * g + 1;
      exception when sqlstate '22023' then
        if sqlerrm <> 'circle_too_small' then raise; end if;
      end;
      base := base + n;
      if base > 330 then base := 1; end if;
      delete from hearth.circles where id = cid;
    end loop;
  end loop;
end $$;

-- ── latecomers slot in, over and over ──
do $$
declare
  shape int[]; cid uuid; n int; g int; j int; who uuid; touched int; refused int; same boolean;
begin
  foreach shape slice 1 in array array[[3,1],[7,1],[5,2],[11,2],[7,3],[25,3]] loop
    n := shape[1]; g := shape[2]; refused := 0;
    cid := pg_temp.drawn(1, n, g, 0.4);
    for j in 1..12 loop
      who := pg_temp.uid(200 + j);
      create temp table snap on commit drop as select * from hearth.assignments where circle_id = cid;
      begin
        perform set_config('hearth.mending', 'on', true);
        insert into hearth.members (circle_id, profile_id, display_name) values (cid, who, 'Late ' || j);
        perform hearth.mend_in(cid, who);      -- checks every rule itself
        perform set_config('hearth.mending', 'off', true);
        if (select count(*) from hearth.assignments where circle_id = cid and santa_id = who) <> g
           or (select count(*) from hearth.assignments where circle_id = cid and giftee_id = who) <> g then
          raise exception 'FAIL a latecomer didn''t get % missions and % Santas', g, g;
        end if;
        -- nobody who had opened their mission was touched: same giftee, still opened
        select count(*) into touched from snap s
        where s.opened_at is not null
          and not exists (select 1 from hearth.assignments a where a.circle_id = s.circle_id and a.santa_id = s.santa_id
                          and a.giftee_id = s.giftee_id and a.opened_at = s.opened_at);
        if touched > 0 then raise exception 'FAIL a latecomer changed % opened mission(s) (n=%, g=%)', touched, n, g; end if;
      exception when sqlstate '22023' then
        if sqlerrm <> 'cant_slot_in' then raise; end if;
        -- refused: nothing changed, and they're not in
        refused := refused + 1;
        select (select array_agg(row(loop, santa_id, giftee_id, opened_at)::text order by loop, santa_id) from hearth.assignments where circle_id = cid)
             = (select array_agg(row(loop, santa_id, giftee_id, opened_at)::text order by loop, santa_id) from snap) into same;
        if not same or exists (select 1 from hearth.members where circle_id = cid and profile_id = who) then
          raise exception 'FAIL a refused latecomer left changes behind';
        end if;
      end;
      drop table snap;
      -- as people open their missions over time, it gets harder to slot anyone in
      update hearth.assignments set opened_at = now() where circle_id = cid and opened_at is null and random() < 0.1;
    end loop;
    if n >= 11 and refused > 3 then raise exception 'FAIL % of 12 latecomers refused in a circle of % (g=%)', refused, n, g; end if;
    delete from hearth.circles where id = cid;
  end loop;
end $$;

-- ── through the API ──
set role service_role;
create temp table t (k text primary key, v jsonb);
insert into t values ('c', public.api_create_circle(pg_temp.uid(300), 'Office', 1, now() + interval '9 days', 'Asia/Kolkata'));
select public.api_join_circle(pg_temp.uid(300 + i), (select v->>'invite_code' from t where k = 'c'), 'Office ' || i, 'wish ' || i) from generate_series(1, 4) i;
select public.api_draw_now(pg_temp.uid(300), (select (v->>'id')::uuid from t where k = 'c'));
-- a wish written (or changed) after the draw reaches the Santa
select public.api_join_circle(pg_temp.uid(301), (select v->>'invite_code' from t where k = 'c'), 'Office 1', 'a new wish', '{}', '{}', null, null, null, null, null, 'ok');
reset role;
create temp table santa1 as select santa_id from hearth.assignments where circle_id = (select (v->>'id')::uuid from t where k = 'c') and giftee_id = pg_temp.uid(301);
grant select on santa1 to service_role;
set role service_role;
select pg_temp.ok((select public.api_my_missions(santa_id) -> 0 -> 'missions' -> 0 -> 'giftee' ->> 'wish' = 'a new wish' from santa1), 'a wish changed after the draw reaches the Santa');
-- leaving after the draw
select pg_temp.ok((public.api_leave_circle(pg_temp.uid(302), (select (v->>'id')::uuid from t where k = 'c')) ->> 'left')::boolean, 'a member can leave after the draw');
select pg_temp.ok(jsonb_array_length(public.api_my_missions(pg_temp.uid(302))) = 0, 'and has no missions after');
-- the organizer removes someone after the draw
select pg_temp.ok((public.api_remove_member(pg_temp.uid(300), (select (v->>'id')::uuid from t where k = 'c'), pg_temp.uid(303)) ->> 'removed')::boolean, 'the organizer can remove someone after the draw');
-- down to 3: nobody else can leave
select pg_temp.expect_error(format($q$select public.api_leave_circle(%L, %L)$q$, pg_temp.uid(304), (select v->>'id' from t where k = 'c')), 'circle_too_small', 'a 3-person circle can''t lose anyone');
-- a latecomer joins
select pg_temp.ok((public.api_join_circle(pg_temp.uid(310), (select v->>'invite_code' from t where k = 'c'), 'Newbie') ->> 'late')::boolean, 'a latecomer joins after the draw');
select pg_temp.ok((select jsonb_array_length(public.api_my_missions(pg_temp.uid(310)) -> 0 -> 'missions') = 1), 'and gets a mission straight away');
-- everyone has opened: no more latecomers
reset role;
update hearth.assignments set opened_at = now() where circle_id = (select (v->>'id')::uuid from t where k = 'c');
set role service_role;
select pg_temp.expect_error(format($q$select public.api_join_circle(%L, %L, 'Too late')$q$, pg_temp.uid(311), (select v->>'invite_code' from t where k = 'c')),
       'cant_slot_in', 'when everyone has opened their mission, latecomers are told');
-- after the exchange, nobody joins
reset role;
alter table hearth.circles disable trigger circles_guard;
update hearth.circles set exchange_at = now() - interval '1 hour', draw_at = now() - interval '3 days' where id = (select (v->>'id')::uuid from t where k = 'c');
alter table hearth.circles enable trigger circles_guard;
update hearth.assignments set opened_at = null where circle_id = (select (v->>'id')::uuid from t where k = 'c');
set role service_role;
select pg_temp.expect_error(format($q$select public.api_join_circle(%L, %L, 'Way too late')$q$, pg_temp.uid(312), (select v->>'invite_code' from t where k = 'c')),
       'circle_drawn', 'nobody joins after the exchange');
reset role;

-- ── deleting an account after the draw mends that person's loops ──
create temp table acct as select pg_temp.drawn(320, 6, 1, 0) as id;
delete from auth.users where id = pg_temp.uid(321);
select pg_temp.ok((select count(*) = 5 from hearth.assignments where circle_id = (select id from acct))
                  and not exists (select 1 from hearth.assignments where circle_id = (select id from acct) and pg_temp.uid(321) in (santa_id, giftee_id)),
                  'a deleted account leaves the loop mended');
-- even when the circle is too small to mend, the account still goes
create temp table acct2 as select pg_temp.drawn(330, 3, 1, 0) as id;
delete from auth.users where id = pg_temp.uid(331);
select pg_temp.ok(not exists (select 1 from hearth.profiles where id = pg_temp.uid(331)), 'an account can always be deleted');

-- ── health shows the season's end as a date ──
set role service_role;
select pg_temp.ok((public.api_health() -> 'flags' ->> 'season_ends') like '2027-01-15%', 'health shows when the season ends');
reset role;

\echo 'all 0005 tests passed'
