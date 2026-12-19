-- Tests for 0001_init.sql. Every failure raises, so psql stops with ON_ERROR_STOP.
\set QUIET on
\o /dev/null

create function pg_temp.expect_error(q text, want_state text, label text) returns void language plpgsql as $$
begin
  execute q;
  raise exception 'FAIL %: expected error %, got none', label, want_state;
exception when others then
  if sqlstate <> want_state then
    raise exception 'FAIL %: expected %, got % (%)', label, want_state, sqlstate, sqlerrm;
  end if;
end $$;

create function pg_temp.ok(cond boolean, label text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FAIL %', label; end if;
end $$;

insert into auth.users values
  ('00000000-0000-0000-0000-00000000000a', 'riya@example.com'),
  ('00000000-0000-0000-0000-00000000000b', 'arjun@example.com');

-- 1 · Every table is locked: RLS on, no grants to the public API roles.
select pg_temp.ok(bool_and(c.relrowsecurity), 'RLS on every hearth table')
from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'hearth' and c.relkind = 'r';

select pg_temp.ok(not has_schema_privilege(r, 'hearth', 'usage'), 'no schema usage for ' || r)
from unnest(array['anon', 'authenticated', 'service_role']) r;

-- 2 · Only service_role can call the API functions.
select pg_temp.ok(not has_function_privilege(r, p.oid, 'execute'), r || ' cannot run ' || p.proname)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace, unnest(array['anon', 'authenticated']) r
where n.nspname = 'public' and p.proname like 'api\_%';

select pg_temp.ok(bool_and(has_function_privilege('service_role', p.oid, 'execute')), 'service_role runs every api_ function')
from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'api\_%';

-- …and it really is denied when tried, not just on paper.
set role anon;
select pg_temp.expect_error($q$select public.api_health()$q$, '42501', 'anon calls api_health');
select pg_temp.expect_error($q$select * from hearth.profiles$q$, '42501', 'anon reads profiles');
reset role;
set role authenticated;
select pg_temp.expect_error($q$select public.api_me('00000000-0000-0000-0000-00000000000a', 'x@y.z')$q$, '42501', 'authenticated calls api_me');
select pg_temp.expect_error($q$insert into hearth.circles (name) values ('x')$q$, '42501', 'authenticated writes circles');
reset role;

-- 3 · api_me creates the profile once, keeps the first name, lowercases email.
set role service_role;
select pg_temp.ok((public.api_health() ->> 'ok')::boolean, 'health ok');
select pg_temp.ok((public.api_health() -> 'flags' ->> 'fire_full') = 'false', 'flags visible to health');

select pg_temp.ok(
  (public.api_me('00000000-0000-0000-0000-00000000000a', 'Riya@Example.com', '  Riya   Sharma ') ->> 'name') = 'Riya Sharma',
  'name cleaned on first sign-in');
select pg_temp.ok(
  (public.api_me('00000000-0000-0000-0000-00000000000a', 'riya@example.com', 'Someone Else') ->> 'name') = 'Riya Sharma',
  'existing name kept');
select pg_temp.ok(
  (public.api_me('00000000-0000-0000-0000-00000000000a', 'riya@example.com') ->> 'email') = 'riya@example.com',
  'email lowercased');
select pg_temp.ok(
  jsonb_array_length(public.api_me('00000000-0000-0000-0000-00000000000a', 'riya@example.com') -> 'circles') = 0,
  'no circles yet');
select pg_temp.ok(
  char_length(public.api_me('00000000-0000-0000-0000-00000000000b', 'arjun@example.com', repeat('A', 90)) ->> 'name') = 40,
  'very long Google name is cut, not rejected');

select pg_temp.ok((public.api_set_name('00000000-0000-0000-0000-00000000000a', ' Riya ') ->> 'name') = 'Riya', 'set name');
select pg_temp.expect_error($q$select public.api_set_name('00000000-0000-0000-0000-00000000000a', '   ')$q$, '22023', 'blank name');
select pg_temp.expect_error($q$select public.api_set_name('00000000-0000-0000-0000-00000000000a', repeat('x', 41))$q$, '22001', 'name too long');
select pg_temp.expect_error($q$select public.api_set_name('00000000-0000-0000-0000-0000000000ff', 'Ghost')$q$, '22023', 'unknown profile');
reset role;

-- 4 · Table rules hold even for direct writes (as the owner).
select pg_temp.expect_error($q$
  insert into hearth.circles (name, invite_code, gifts_per_person, exchange_at, timezone, draw_at)
  values ('x', 'ember-otter-4821', 4, now() + interval '10 days', 'Asia/Kolkata', now())$q$, '23514', 'gifts per person > 3');
select pg_temp.expect_error($q$
  insert into hearth.circles (name, invite_code, exchange_at, timezone, draw_at)
  values ('x', 'ember-otter-4821', now() + interval '10 days', 'Asia/Kolkata', now() + interval '9 days 12 hours')$q$, '23514', 'draw < a day before exchange');
select pg_temp.expect_error($q$
  insert into hearth.circles (name, invite_code, exchange_at, timezone, draw_at)
  values ('x', 'Ember Otter', now() + interval '10 days', 'Asia/Kolkata', now())$q$, '23514', 'invite code format');
select pg_temp.expect_error($q$
  insert into hearth.circles (name, invite_code, exchange_at, timezone, draw_at, budget_amount)
  values ('x', 'ember-otter-4821', now() + interval '10 days', 'Asia/Kolkata', now(), 1000)$q$, '23514', 'budget without currency');

insert into hearth.circles (id, name, organizer_id, invite_code, exchange_at, timezone, draw_at, budget_amount, budget_currency)
values ('00000000-0000-0000-0000-0000000000c1', 'College Gang', '00000000-0000-0000-0000-00000000000a', 'ember-otter-4821',
        now() + interval '10 days', 'Asia/Kolkata', now() + interval '7 days', 1000, 'INR');
select pg_temp.expect_error($q$
  insert into hearth.circles (name, invite_code, exchange_at, timezone, draw_at)
  values ('y', 'ember-otter-4821', now() + interval '10 days', 'Asia/Kolkata', now())$q$, '23505', 'invite codes unique');

insert into hearth.members (circle_id, profile_id, display_name)
values ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000000a', 'Riya'),
       ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-00000000000b', 'Arjun');
select pg_temp.expect_error($q$update hearth.members set wish = repeat('w', 281)$q$, '23514', 'wish too long');
select pg_temp.expect_error($q$update hearth.members set likes = '{a,b,c,d}'$q$, '23514', 'more than 3 likes');
select pg_temp.expect_error($q$update hearth.members set x_handle = '@riya'$q$, '23514', 'x handle with @');
select pg_temp.expect_error($q$update hearth.members set instagram = 'riya s'$q$, '23514', 'instagram with space');
select pg_temp.expect_error($q$update hearth.members set wishlist_url = 'http://amazon.in/x'$q$, '23514', 'wishlist must be https');
select pg_temp.expect_error($q$
  insert into hearth.assignments (circle_id, loop, santa_id, giftee_id)
  values ('00000000-0000-0000-0000-0000000000c1', 1, '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000a')$q$,
  '23514', 'nobody is their own Santa');
select pg_temp.expect_error($q$
  insert into hearth.assignments (circle_id, loop, santa_id, giftee_id)
  values ('00000000-0000-0000-0000-0000000000c1', 4, '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b')$q$,
  '23514', 'loop 4 does not exist');

-- my circles show up in api_me
set role service_role;
select pg_temp.ok(
  (public.api_me('00000000-0000-0000-0000-00000000000a', 'riya@example.com') -> 'circles' -> 0 ->> 'organizer')::boolean,
  'organizer flag in api_me');
select pg_temp.ok(
  not (public.api_me('00000000-0000-0000-0000-00000000000b', 'arjun@example.com') -> 'circles' -> 0 ->> 'organizer')::boolean,
  'member is not organizer');
reset role;

-- 5 · Deleting the sign-in account removes everything of theirs; their circle survives without an organizer.
delete from auth.users where id = '00000000-0000-0000-0000-00000000000a';
select pg_temp.ok(not exists (select 1 from hearth.profiles where id = '00000000-0000-0000-0000-00000000000a'), 'profile gone');
select pg_temp.ok(not exists (select 1 from hearth.members where profile_id = '00000000-0000-0000-0000-00000000000a'), 'membership gone');
select pg_temp.ok((select organizer_id is null from hearth.circles where id = '00000000-0000-0000-0000-0000000000c1'), 'circle kept, organizer cleared');

-- 6 · Rate limit counts and stops.
select pg_temp.ok(hearth.hit('test', 2, 3600) and hearth.hit('test', 2, 3600) and not hearth.hit('test', 2, 3600), 'rate limit 2/hour');

-- 7 · clean()
select pg_temp.ok(hearth.clean(E'  a\tb\n\nc  ', 10) = 'a b c', 'clean squashes whitespace');
select pg_temp.ok(hearth.clean(E'hi\x01', 10) = 'hi', 'clean drops control characters');
select pg_temp.ok(hearth.clean('   ', 10) is null, 'clean empty -> null');

\echo 'all 0001 tests passed'
