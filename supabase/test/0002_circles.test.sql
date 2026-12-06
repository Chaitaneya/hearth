-- Tests for 0002_circles.sql. Every failure raises, so psql stops with ON_ERROR_STOP.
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

insert into auth.users values
  ('00000000-0000-0000-0000-0000000000a1', 'org@example.com'),
  ('00000000-0000-0000-0000-0000000000b2', 'riya@example.com'),
  ('00000000-0000-0000-0000-0000000000c3', 'arjun@example.com');

set role service_role;
select public.api_me('00000000-0000-0000-0000-0000000000a1', 'org@example.com', 'Olivia');
select public.api_me('00000000-0000-0000-0000-0000000000b2', 'riya@example.com', 'Riya');
select public.api_me('00000000-0000-0000-0000-0000000000c3', 'arjun@example.com', 'Arjun');

-- ── starting a circle: the rules ──
select pg_temp.expect_error($q$select public.api_create_circle('00000000-0000-0000-0000-0000000000a1', '  ', 1, now() + interval '10 days', 'Asia/Kolkata')$q$, 'name_required', 'circle needs a name');
select pg_temp.expect_error($q$select public.api_create_circle('00000000-0000-0000-0000-0000000000a1', 'X', 4, now() + interval '10 days', 'Asia/Kolkata')$q$, 'bad_gifts', 'gifts per person is 1–3');
select pg_temp.expect_error($q$select public.api_create_circle('00000000-0000-0000-0000-0000000000a1', 'X', 1, now() + interval '1 day', 'Asia/Kolkata')$q$, 'exchange_too_soon', 'exchange at least 2 days away');
select pg_temp.expect_error($q$select public.api_create_circle('00000000-0000-0000-0000-0000000000a1', 'X', 1, '2027-03-01', 'Asia/Kolkata')$q$, 'exchange_too_late', 'exchange before the season ends');
select pg_temp.expect_error($q$select public.api_create_circle('00000000-0000-0000-0000-0000000000a1', 'X', 1, now() + interval '10 days', 'Mars/Olympus')$q$, 'bad_timezone', 'real timezone');
select pg_temp.expect_error($q$select public.api_create_circle('00000000-0000-0000-0000-0000000000a1', 'X', 1, now() + interval '10 days', 'Asia/Kolkata', now() + interval '9 days')$q$, 'draw_too_late', 'draw at least 2 days before the exchange');
select pg_temp.expect_error($q$select public.api_create_circle('00000000-0000-0000-0000-0000000000a1', 'X', 1, now() + interval '10 days', 'Asia/Kolkata', null, 1000)$q$, 'bad_budget', 'budget needs a currency');
select pg_temp.expect_error($q$select public.api_create_circle('00000000-0000-0000-0000-0000000000a1', 'X', 1, now() + interval '10 days', 'Asia/Kolkata', now() - interval '1 day')$q$, 'draw_too_soon', 'draw is in the future');
select pg_temp.expect_error($q$select public.api_create_circle('00000000-0000-0000-0000-0000000000a1', 'X', 1, now() + interval '59 hours', 'Asia/Kolkata')$q$, 'exchange_too_soon', 'exchange needs time to join and buy');

create temp table t (k text primary key, v jsonb);
grant all on t to service_role;
insert into t values ('c', public.api_create_circle('00000000-0000-0000-0000-0000000000a1', '  College   Gang ', 2,
  now() + interval '12 days', 'Asia/Kolkata', null, 1000, 'inr', 'everyone'));
select pg_temp.ok((select v->>'name' = 'College Gang' from t where k = 'c'), 'name cleaned');
select pg_temp.ok((select (v->>'invite_code') ~ '^[a-z]+-[a-z]+-[0-9]{4}$' from t where k = 'c'), 'friendly invite code');
select pg_temp.ok((select (v->>'draw_at')::timestamptz between now() + interval '8 days 23 hours' and now() + interval '9 days 1 hour' from t where k = 'c'), 'draw defaults to 3 days before the exchange');
select pg_temp.ok((select v->>'budget_currency' = 'INR' and (v->>'members')::int = 1 from t where k = 'c'), 'currency upper-cased; organizer is the first member');
insert into t values ('soon', public.api_create_circle('00000000-0000-0000-0000-0000000000a1', 'Soon', 1, now() + interval '61 hours', 'Asia/Kolkata'));
select pg_temp.ok((select (v->>'draw_at')::timestamptz between now() + interval '12 hours' and now() + interval '14 hours' from t where k = 'soon'), 'exchange under 3 days away: draw 2 days before, not in the past');
reset role;
update hearth.circles set exchange_at = now() + interval '50 hours', draw_at = now() + interval '1 hour' where id = (select (v->>'id')::uuid from t where k = 'soon');
set role service_role;
select pg_temp.ok((select public.api_update_circle('00000000-0000-0000-0000-0000000000a1', c.id, 'Soon renamed', 1, c.exchange_at, c.timezone) ->> 'name' = 'Soon renamed'
                   from t, lateral (select * from public.api_my_circle('00000000-0000-0000-0000-0000000000a1', (t.v->>'id')::uuid) j,
                                    lateral (select (j->'circle'->>'id')::uuid as id, (j->'circle'->>'exchange_at')::timestamptz as exchange_at, j->'circle'->>'timezone' as timezone) x) c
                   where t.k = 'soon'), 'renaming close to the draw keeps the dates as they are');
select public.api_delete_circle('00000000-0000-0000-0000-0000000000a1', (v->>'id')::uuid) from t where k = 'soon';

-- ── the invite link ──
select pg_temp.ok((public.api_circle_preview(upper((select v->>'invite_code' from t where k = 'c'))) ->> 'organizer') = 'Olivia', 'preview by code (any case) shows the organizer');
select pg_temp.ok(not (public.api_circle_preview((select v->>'invite_code' from t where k = 'c')) ? 'invite_code'), 'preview does not leak anything private');
select pg_temp.expect_error($q$select public.api_circle_preview('nope-nope-0000')$q$, 'invite_not_found', 'unknown code');
select pg_temp.expect_error(format($q$select public.api_circle_preview(%L, 'ip1') from generate_series(1, 61)$q$, (select v->>'invite_code' from t where k = 'c')), 'slow_down', 'guessing codes in bulk is slowed down');

-- ── joining, and editing your answers ──
select pg_temp.expect_error(format($q$select public.api_join_circle('00000000-0000-0000-0000-0000000000b2', %L, ' ')$q$, (select v->>'invite_code' from t where k = 'c')), 'name_required', 'join needs a name');
select pg_temp.expect_error(format($q$select public.api_join_circle('00000000-0000-0000-0000-0000000000b2', %L, 'Riya', null, '{a,b,c,d}')$q$, (select v->>'invite_code' from t where k = 'c')), 'too_many_chips', 'at most 3 likes');
select pg_temp.expect_error(format($q$select public.api_join_circle('00000000-0000-0000-0000-0000000000b2', %L, 'Riya', null, array[repeat('x', 25)])$q$, (select v->>'invite_code' from t where k = 'c')), 'bad_chip', 'chips are short');
insert into t values ('j', public.api_join_circle('00000000-0000-0000-0000-0000000000b2', (select v->>'invite_code' from t where k = 'c'),
  'Riya', 'a really good book', '{coffee,plants}', '{candles}', 'https://www.amazon.in/hz/wishlist/ls/X', 'riya-s', 'riya', null, null, 'ok'));
select pg_temp.ok((select (v->>'joined')::boolean and v->'me'->>'wish' = 'a really good book' and v->'me'->>'wish_status' = 'ok' from t where k = 'j'), 'joined with a wish');
select pg_temp.ok((select (v->'circle'->>'members')::int = 2 from t where k = 'j'), 'member count');
insert into t values ('j2', public.api_join_circle('00000000-0000-0000-0000-0000000000b2', (select v->>'invite_code' from t where k = 'c'),
  'Riya S', 'a cozy blanket', '{}', '{}', null, null, null, null, null, 'held'));
select pg_temp.ok((select not (v->>'joined')::boolean and v->'me'->>'display_name' = 'Riya S' and v->'me'->>'wish_status' = 'held' and (v->'circle'->>'members')::int = 2 from t where k = 'j2'), 'joining again edits your answers');
select pg_temp.expect_error(format($q$select public.api_join_circle('00000000-0000-0000-0000-0000000000c3', %L, 'Arjun', null, '{}', '{}', 'http://evil.example')$q$, (select v->>'invite_code' from t where k = 'c')), '23514', 'wishlist must be https');
select public.api_join_circle('00000000-0000-0000-0000-0000000000c3', (select v->>'invite_code' from t where k = 'c'), 'Arjun');

-- ── what each person can see ──
select pg_temp.ok((select jsonb_array_length(public.api_my_circle('00000000-0000-0000-0000-0000000000a1', (v->>'id')::uuid) -> 'people') = 3 from t where k = 'c'), 'organizer sees who joined');
select pg_temp.ok(not (select (public.api_my_circle('00000000-0000-0000-0000-0000000000a1', (v->>'id')::uuid) -> 'people')::text like '%blanket%' from t where k = 'c'), 'organizer never sees wishes');
select pg_temp.ok((select (public.api_my_circle('00000000-0000-0000-0000-0000000000b2', (v->>'id')::uuid) ->> 'people') is null from t where k = 'c'), 'members do not get the people list');
select pg_temp.ok((select public.api_my_circle('00000000-0000-0000-0000-0000000000b2', (v->>'id')::uuid) -> 'me' ->> 'wish' = 'a cozy blanket' from t where k = 'c'), 'members see their own answers');

-- ── organizer tools ──
insert into t values ('n', (select public.api_new_invite('00000000-0000-0000-0000-0000000000a1', (v->>'id')::uuid) from t where k = 'c'));
select pg_temp.ok((select (select v->>'invite_code' from t where k = 'n') <> (select v->>'invite_code' from t where k = 'c')), 'new link rotates the code');
select pg_temp.expect_error(format($q$select public.api_circle_preview(%L)$q$, (select v->>'invite_code' from t where k = 'c')), 'invite_not_found', 'old link stops working');
select pg_temp.expect_error(format($q$select public.api_new_invite('00000000-0000-0000-0000-0000000000b2', %L)$q$, (select v->>'id' from t where k = 'c')), 'not_organizer', 'only the organizer rotates links');
select pg_temp.ok((select (public.api_update_circle('00000000-0000-0000-0000-0000000000a1', (v->>'id')::uuid, 'College Gang 2026', 1,
  now() + interval '14 days', 'Europe/London', null, null, null, 'both_agree') ->> 'reveal') = 'both_agree' from t where k = 'c'), 'organizer changes settings before the draw');
select pg_temp.expect_error(format($q$select public.api_remove_member('00000000-0000-0000-0000-0000000000b2', %L, '00000000-0000-0000-0000-0000000000c3')$q$, (select v->>'id' from t where k = 'c')), 'not_organizer', 'members cannot remove people');
select pg_temp.ok((select (public.api_remove_member('00000000-0000-0000-0000-0000000000a1', (v->>'id')::uuid, '00000000-0000-0000-0000-0000000000c3') ->> 'removed')::boolean from t where k = 'c'), 'organizer removes someone');
select pg_temp.expect_error(format($q$select public.api_leave_circle('00000000-0000-0000-0000-0000000000a1', %L)$q$, (select v->>'id' from t where k = 'c')), 'organizer_cannot_leave', 'organizer must hand over first');
select pg_temp.ok((select (public.api_leave_circle('00000000-0000-0000-0000-0000000000b2', (v->>'id')::uuid) ->> 'left')::boolean from t where k = 'c'), 'a member can leave before the draw');
select pg_temp.ok((select jsonb_array_length(public.api_me('00000000-0000-0000-0000-0000000000b2', 'riya@example.com') -> 'circles') = 0), 'left circles disappear from api_me');

-- after the reveal: settings stay locked and nobody new can join (late joins during the draw: 0005 tests)
reset role;
update hearth.circles set status = 'revealed' where id = (select (v->>'id')::uuid from t where k = 'c');
set role service_role;
select pg_temp.expect_error(format($q$select public.api_join_circle('00000000-0000-0000-0000-0000000000b2', %L, 'Riya')$q$, (select v->>'invite_code' from t where k = 'n')), 'circle_drawn', 'no joining after the reveal');
select pg_temp.expect_error(format($q$select public.api_update_circle('00000000-0000-0000-0000-0000000000a1', %L, 'X', 1, now() + interval '14 days', 'Asia/Kolkata')$q$, (select v->>'id' from t where k = 'c')), 'circle_drawn', 'settings lock at the draw');

select pg_temp.ok((select (public.api_delete_circle('00000000-0000-0000-0000-0000000000a1', (v->>'id')::uuid) ->> 'deleted')::boolean from t where k = 'c'), 'organizer deletes the circle');
reset role;
select pg_temp.ok(not exists (select 1 from hearth.members where circle_id = (select (v->>'id')::uuid from t where k = 'c')), 'deleting a circle removes its members');

\echo 'all 0002 tests passed'
