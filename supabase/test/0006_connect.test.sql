-- Tests for 0006: connecting a Mac, syncing, disconnecting.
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
create function pg_temp.uid(i int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-0000007' || lpad(i::text, 5, '0'))::uuid $$;

insert into auth.users select pg_temp.uid(i), 'mac' || i || '@example.com' from generate_series(1, 5) i;
set role service_role;
select public.api_me(pg_temp.uid(i), 'mac' || i || '@example.com', 'Mac ' || i) from generate_series(1, 5) i;

-- ── connecting ──
select public.api_connect_start(pg_temp.uid(1), pg_temp.h('CODE0001'));
create temp table t (k text primary key, v jsonb);
insert into t values ('fin', public.api_connect_finish(pg_temp.h('CODE0001'), pg_temp.h('token-one'), ' Olivia’s MacBook Air ', 'ip-a'));
select pg_temp.ok((select v->>'name' = 'Mac 1' and v->>'device' is not null from t where k = 'fin'), 'a code connects a Mac');
select pg_temp.ok(public.api_connect_finish(pg_temp.h('CODE0001'), pg_temp.h('token-two')) ->> 'error' = 'code_invalid', 'a code works once');
select pg_temp.ok(public.api_connect_finish(pg_temp.h('NOPE0000'), pg_temp.h('token-two')) ->> 'error' = 'code_invalid', 'made-up codes don''t work');
select public.api_connect_start(pg_temp.uid(1), pg_temp.h('CODE0002'));
reset role;
update hearth.connect_codes set expires_at = now() - interval '1 second' where code_hash = decode(pg_temp.h('CODE0002'), 'hex');
set role service_role;
select pg_temp.ok(public.api_connect_finish(pg_temp.h('CODE0002'), pg_temp.h('token-two')) ->> 'error' = 'code_invalid', 'codes expire');
-- each wrong guess is its own request in real life; the counter has to survive a wrong answer
do $$ begin for g in 1..12 loop perform public.api_connect_finish(pg_temp.h('X' || g), pg_temp.h('t' || g), null, 'ip-guess'); end loop; end $$;
select pg_temp.expect_error($q$select public.api_connect_finish(pg_temp.h('X13'), pg_temp.h('t13'), null, 'ip-guess')$q$, 'slow_down', 'guessing codes in bulk is slowed down');
do $$ begin for g in 1..60 loop perform public.api_circle_preview('nope-nope-' || lpad(g::text, 4, '0'), 'ip-guess-2'); end loop; end $$;
select pg_temp.expect_error($q$select public.api_circle_preview('nope-nope-9999', 'ip-guess-2')$q$, 'slow_down', 'guessing invite codes counts wrong guesses too');

-- ── syncing ──
insert into t values ('c', public.api_create_circle(pg_temp.uid(1), 'Mac circle', 1, now() + interval '9 days', 'Asia/Kolkata'));
select public.api_join_circle(pg_temp.uid(i), (select v->>'invite_code' from t where k = 'c'), 'Mac ' || i, 'wish ' || i) from generate_series(2, 3) i;
insert into t values ('s0', public.api_device_sync(pg_temp.h('token-one')));
select pg_temp.ok((select v->>'name' = 'Mac 1' and jsonb_array_length(v->'circles') = 1 and jsonb_array_length(v->'missions') = 0
                   and (v->'circles'->0->>'is_organizer')::boolean from t where k = 's0'), 'before the draw: your circles, no missions');
select public.api_draw_now(pg_temp.uid(1), (select (v->>'id')::uuid from t where k = 'c'));
insert into t values ('s1', public.api_device_sync(pg_temp.h('token-one')));
select pg_temp.ok((select jsonb_array_length(v->'missions'->0->'missions') = 1 and v->'missions'->0->'missions'->0->'giftee'->>'name' in ('Mac 2', 'Mac 3')
                   from t where k = 's1'), 'after the draw: your mission');
select pg_temp.ok((select not (v::text like '%santa%') from t where k = 's1'), 'sync never says who your Santa is');
select pg_temp.ok((public.api_device_open(pg_temp.h('token-one'), (select (v->>'id')::uuid from t where k = 'c'), 1) ->> 'opened')::boolean, 'open a mission from the Mac');
select pg_temp.ok((select (public.api_my_circle(pg_temp.uid(1), (v->>'id')::uuid) ->> 'opened')::int = 1 from t where k = 'c'), 'it counts as opened');
select pg_temp.expect_error($q$select public.api_device_sync(pg_temp.h('not-a-token'))$q$, 'device_unknown', 'unknown keys get nothing');

-- ── your Macs ──
select pg_temp.ok(jsonb_array_length(public.api_devices(pg_temp.uid(1))) = 1 and public.api_devices(pg_temp.uid(1)) -> 0 ->> 'label' = 'Olivia’s MacBook Air', 'the website lists your Mac');
select pg_temp.ok(jsonb_array_length(public.api_devices(pg_temp.uid(2))) = 0, 'and nobody else''s');
-- five Macs at most: a sixth pushes out the one unused the longest
do $$ begin
  for i in 2..6 loop
    perform public.api_connect_start(pg_temp.uid(1), pg_temp.h('MORE000' || i));
    perform public.api_connect_finish(pg_temp.h('MORE000' || i), pg_temp.h('token-more-' || i), 'Mac ' || i);
  end loop;
end $$;
select pg_temp.ok(jsonb_array_length(public.api_devices(pg_temp.uid(1))) = 5, 'at most 5 Macs');
select pg_temp.expect_error($q$select public.api_device_sync(pg_temp.h('token-one'))$q$, 'device_unknown', 'the oldest one was disconnected');
select pg_temp.expect_error($q$select public.api_device_revoke(pg_temp.uid(2), (select (d->>'id')::uuid from jsonb_array_elements(public.api_devices(pg_temp.uid(1))) d limit 1))$q$,
       'not_found', 'you can''t disconnect someone else''s Mac');
select pg_temp.ok((public.api_device_revoke(pg_temp.uid(1), (select (d->>'id')::uuid from jsonb_array_elements(public.api_devices(pg_temp.uid(1))) d where d->>'label' = 'Mac 2')) ->> 'disconnected')::boolean,
                  'disconnect a Mac from the website');
select pg_temp.expect_error($q$select public.api_device_sync(pg_temp.h('token-more-2'))$q$, 'device_unknown', 'and it can''t sync any more');
select pg_temp.ok((public.api_device_disconnect(pg_temp.h('token-more-3')) ->> 'disconnected')::boolean, 'a Mac can disconnect itself');
select pg_temp.expect_error($q$select public.api_device_sync(pg_temp.h('token-more-3'))$q$, 'device_unknown', 'and is gone after');
-- blocked people's Macs stop syncing
reset role;
update hearth.profiles set blocked = true where id = pg_temp.uid(1);
set role service_role;
select pg_temp.expect_error($q$select public.api_device_sync(pg_temp.h('token-more-4'))$q$, 'blocked', 'a blocked account''s Macs stop syncing');
reset role;
update hearth.profiles set blocked = false where id = pg_temp.uid(1);
-- deleting the account takes its Macs with it
delete from auth.users where id = pg_temp.uid(5);
select pg_temp.ok(not exists (select 1 from hearth.devices where profile_id = pg_temp.uid(5)), 'deleting an account removes its Macs');
select pg_temp.ok(not has_function_privilege('anon', 'public.api_device_sync(text)', 'execute'), 'only the Worker can sync');
\echo 'all 0006 tests passed'
