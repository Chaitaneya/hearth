-- Tests for 0009: the exchange can be 40 hours away, and names are drawn at least a day before it.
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
create function pg_temp.uid(i int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-000000a' || lpad(i::text, 5, '0'))::uuid $$;
create function pg_temp.draw_in(p_k text) returns interval language plpgsql as $$
begin return (select (v->>'draw_at')::timestamptz - now() from t where t.k = p_k); end $$;

insert into auth.users select pg_temp.uid(i), 'sw' || i || '@example.com' from generate_series(1, 2) i;
set role service_role;
select public.api_me(pg_temp.uid(i), 'sw' || i || '@example.com', 'Sw ' || i) from generate_series(1, 2) i;
create temp table t (k text primary key, v jsonb);

-- ── how soon the exchange can be ──
select pg_temp.expect_error($q$select public.api_create_circle(pg_temp.uid(1), 'X', 1, now() + interval '39 hours', 'Asia/Kolkata')$q$,
                            'exchange_too_soon', '39 hours away is too soon');
insert into t values ('40h', public.api_create_circle(pg_temp.uid(1), 'Forty', 1, now() + interval '40 hours 5 minutes', 'Asia/Kolkata'));
select pg_temp.ok(pg_temp.draw_in('40h') between interval '15 hours 55 minutes' and interval '16 hours 5 minutes',
                  '40 hours away: names drawn in 16 hours, a day before the exchange');

-- ── the usual draw time ──
insert into t values ('70h', public.api_create_circle(pg_temp.uid(1), 'Seventy', 1, now() + interval '70 hours', 'Asia/Kolkata'));
select pg_temp.ok(pg_temp.draw_in('70h') between interval '21 hours 55 minutes' and interval '22 hours 5 minutes',
                  'under 3 days away: 2 days before, when that leaves 16 hours to join');
insert into t values ('55h', public.api_create_circle(pg_temp.uid(1), 'Fifty-five', 1, now() + interval '55 hours', 'Asia/Kolkata'));
select pg_temp.ok(pg_temp.draw_in('55h') between interval '15 hours 55 minutes' and interval '16 hours 5 minutes',
                  'when 2 days before is too soon to join: 16 hours from now');
insert into t values ('5d', public.api_create_circle(pg_temp.uid(1), 'Five days', 1, now() + interval '5 days', 'Asia/Kolkata'));
select pg_temp.ok(pg_temp.draw_in('5d') between interval '47 hours 55 minutes' and interval '48 hours 5 minutes',
                  'further away: 3 days before, as before');

-- ── a draw time of your own (a second organizer: one person can run 5 circles) ──
insert into t values ('own', public.api_create_circle(pg_temp.uid(2), 'Own', 1, now() + interval '3 days', 'Asia/Kolkata', now() + interval '2 days'));
select pg_temp.ok(pg_temp.draw_in('own') between interval '47 hours 55 minutes' and interval '48 hours 5 minutes',
                  'names can be drawn exactly a day before the exchange');
select pg_temp.expect_error($q$select public.api_create_circle(pg_temp.uid(2), 'X', 1, now() + interval '3 days', 'Asia/Kolkata', now() + interval '2 days 1 hour')$q$,
                            'draw_too_late', 'names drawn under a day before the exchange');

-- ── the table's own rule ──
reset role;
select pg_temp.ok((select count(*) = 1 from pg_constraint
                   where conrelid = 'hearth.circles'::regclass and pg_get_constraintdef(oid) like '%draw_at <= (exchange_at - %'),
                  'one draw rule on the table, not two');
select pg_temp.expect_error($q$update hearth.circles set draw_at = exchange_at - interval '23 hours' where id = (select (v->>'id')::uuid from t where k = '5d')$q$,
                            '23514', 'the table keeps a day between the draw and the exchange');

\o
\echo 'all 0009 tests passed'
