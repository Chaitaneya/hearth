-- Hearth · 0010 · the Big Fire: leave one wish, and it turns up under a stranger's tree
--   • a wish is a first name, a place and a few words. No handles, links or contact details, ever.
--   • nobody sees a wish until it has passed both the Worker's word rules and the AI safety check. If the AI can't be
--     reached, the wish waits ('pending'); it's never shown unchecked.
--   • changing a wish makes a new one with a new id, so the old words leave every Mac at its next look.
--   • a Mac gets at most 2 wishes a day, the ones that have travelled least first, never the same one twice and never
--     your own (when the Mac is connected). It needs no account: each Mac makes a random key, and only its hash is here.
--   • one report takes a wish away from everybody until a person has looked at it, and its writer can't put up another
--     until then.
--   • when the season ends, the 5-minute job deletes all of it.
-- To review: open hearth.bigfire_wishes, status 'held'. To let one through, set its status to 'ok' and the writer's
-- hearth.profiles.fire_held to false. To stop everything, turn on the flag 'bigfire_paused'.
-- New short codes: fire_paused, fire_closed, fire_held, fire_name_required, fire_place_required, fire_wish_required,
-- fire_too_young.

-- The table was made in 0001 and has never been used. Hearth asks for a birth year only to check it, so it isn't kept.
alter table hearth.bigfire_wishes drop column birth_year;
alter table hearth.bigfire_wishes drop column batched_at;            -- (the static files it was for were never built)
alter table hearth.bigfire_wishes add column held_why text check (held_why in ('check', 'report'));
alter table hearth.bigfire_wishes add column held_code text check (char_length(held_code) <= 40);
alter table hearth.bigfire_wishes add column tried_at timestamptz;   -- last time the AI check was asked
create index bigfire_least_idx on hearth.bigfire_wishes (landed_count) where status = 'ok';

-- Somebody reported this person's wish and nobody has looked yet.
alter table hearth.profiles add column fire_held boolean not null default false;

-- A Mac that asks for wishes. No name, no account: a hash of a random key the Mac made up.
create table hearth.fire_macs (
  id            uuid primary key default gen_random_uuid(),
  key_hash      bytea not null unique,
  day           date not null default (now() at time zone 'utc')::date,   -- the day `given` counts (UTC)
  given         smallint not null default 0,                              -- counted here, so a deleted wish doesn't free up a place
  created_at    timestamptz not null default now(),
  last_seen_at  timestamptz not null default now()
);
create table hearth.fire_deliveries (
  mac_id        uuid not null references hearth.fire_macs (id) on delete cascade,
  wish_id       uuid not null references hearth.bigfire_wishes (id) on delete cascade,
  delivered_at  timestamptz not null default now(),
  primary key (mac_id, wish_id)
);
create index fire_deliveries_wish_idx on hearth.fire_deliveries (wish_id);

alter table hearth.fire_macs enable row level security;
alter table hearth.fire_deliveries enable row level security;
revoke all on hearth.fire_macs, hearth.fire_deliveries from public, anon, authenticated;

create function hearth.season_over() returns boolean
language sql stable set search_path = '' as $$
  select now() >= coalesce((select (value #>> '{}')::timestamptz from hearth.flags where key = 'season_ends'), '2027-01-15');
$$;

-- ───────── the website ─────────

/** Your wish and how it's doing, and how many wishes are by the fire. */
create function public.api_fire_me(p_uid uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  me hearth.profiles := hearth.me(p_uid);
begin
  return jsonb_build_object(
    'paused', hearth.flag_on('bigfire_paused'),
    'closed', hearth.season_over(),
    'held', me.fire_held,
    'by_the_fire', (select count(*) from hearth.bigfire_wishes where status = 'ok'),
    'wish', (select jsonb_build_object('id', w.id, 'name', w.first_name, 'place', w.place, 'wish', w.wish, 'note', w.note,
                                       'status', w.status, 'held_why', w.held_why, 'held_code', w.held_code,
                                       'reached', w.landed_count, 'at', w.created_at)
             from hearth.bigfire_wishes w where w.profile_id = p_uid));
end;
$$;

/** Leave a wish, or change it. It waits for the AI check ('pending') whatever happens. */
create function public.api_fire_save(p_uid uuid, p_name text, p_place text, p_wish text, p_note text default null, p_old_enough boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  me hearth.profiles := hearth.me(p_uid);
  nm text := hearth.clean(p_name, 20);
  pl text := hearth.clean(p_place, 40);
  wi text := hearth.clean(p_wish, 140);
  nt text := hearth.clean(p_note, 100);
begin
  if hearth.season_over() then perform hearth.fail('fire_closed'); end if;
  if hearth.flag_on('bigfire_paused') then perform hearth.fail('fire_paused'); end if;
  if nm is null then perform hearth.fail('fire_name_required'); end if;
  if pl is null then perform hearth.fail('fire_place_required'); end if;
  if wi is null then perform hearth.fail('fire_wish_required'); end if;
  if p_old_enough is not true then perform hearth.fail('fire_too_young'); end if;
  select * into me from hearth.profiles where id = p_uid for update;       -- one save at a time
  if me.fire_held then perform hearth.fail('fire_held'); end if;
  -- saving the same words again changes nothing
  if not exists (select 1 from hearth.bigfire_wishes w where w.profile_id = p_uid and w.status in ('ok', 'pending')
                 and (w.first_name, w.place, w.wish) = (nm, pl, wi) and w.note is not distinct from nt) then
    if not hearth.hit('fire-save:' || p_uid, 8, 86400) then raise exception 'slow_down'; end if;
    delete from hearth.bigfire_wishes where profile_id = p_uid;
    insert into hearth.bigfire_wishes (profile_id, first_name, place, wish, note, consent_at, tried_at)
    values (p_uid, nm, pl, wi, nt, now(), now());
  end if;
  return public.api_fire_me(p_uid);
end;
$$;

/** Take your wish back. It leaves every Mac at its next look. */
create function public.api_fire_delete(p_uid uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform hearth.me(p_uid);
  delete from hearth.bigfire_wishes where profile_id = p_uid;
  return public.api_fire_me(p_uid);
end;
$$;

-- ───────── the AI check ─────────

/** What the AI said. Only moves a wish that is still waiting: a report or a change in the meantime wins. */
create function public.api_fire_checked(p_wish uuid, p_ok boolean, p_code text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  update hearth.bigfire_wishes
  set status    = case when p_ok then 'ok' else 'held' end::hearth.text_status,
      held_why  = case when p_ok then null else 'check' end,
      held_code = case when p_ok then null else left(p_code, 40) end
  where id = p_wish and status = 'pending' and p_ok is not null;
  return jsonb_build_object('moved', found);
end;
$$;

/** Every 5 minutes: delete everything once the season is over; otherwise hand out wishes that still need the AI check. */
create function public.api_fire_due() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  waiting jsonb;
  gone int := 0;
begin
  if hearth.season_over() then
    delete from hearth.bigfire_wishes;
    get diagnostics gone = row_count;
    delete from hearth.fire_macs;
    delete from hearth.reports where kind = 'bigfire_wish';
    return jsonb_build_object('waiting', '[]'::jsonb, 'deleted', gone);
  end if;
  with due as (
    select id from hearth.bigfire_wishes
    where status = 'pending' and (tried_at is null or tried_at < now() - interval '4 minutes')
    order by tried_at nulls first, created_at limit 10 for update skip locked
  ), tried as (
    update hearth.bigfire_wishes w set tried_at = now() from due where w.id = due.id
    returning w.id, w.first_name, w.place, w.wish, w.note
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', first_name, 'place', place, 'wish', wish, 'note', note)), '[]'::jsonb)
  into waiting from tried;
  return jsonb_build_object('waiting', waiting, 'deleted', 0);
end;
$$;

-- ───────── the Mac ─────────

/**
 * New wishes for a Mac, at most 2 a day (UTC), and which of the ones it still holds (p_have) are gone: deleted, changed
 * or reported. p_token_hash: the Mac's Secret Santa key if it's connected, so it never brings you your own wish.
 * p_who: hashed address, so nobody can pretend to be a thousand Macs.
 */
create function public.api_fire_gifts(p_key_hash text, p_have uuid[] default '{}', p_token_hash text default null, p_who text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  k bytea := decode(p_key_hash, 'hex');
  mac hearth.fire_macs;
  mine uuid;
  today date := (now() at time zone 'utc')::date;
  room int;
  picked uuid[] := '{}';
  shut boolean := hearth.season_over() or hearth.flag_on('bigfire_paused');
begin
  if p_who is not null and not hearth.hit('fire:' || p_who, 600, 3600) then raise exception 'slow_down'; end if;
  if not shut then
    select * into mac from hearth.fire_macs where key_hash = k for update;
    if not found then
      if p_who is not null and not hearth.hit('fire-new:' || p_who, 60, 86400) then raise exception 'slow_down'; end if;
      insert into hearth.fire_macs (key_hash) values (k) on conflict (key_hash) do nothing;
      select * into mac from hearth.fire_macs where key_hash = k for update;
    end if;
    if p_token_hash is not null then
      select profile_id into mine from hearth.devices where token_hash = decode(p_token_hash, 'hex') and revoked_at is null;
    end if;
    room := case when mac.day = today then 2 - mac.given else 2 end;
    if room > 0 then
      -- skip locked: two Macs asking at once pick different wishes instead of waiting for each other
      select coalesce(array_agg(id), '{}') into picked from (
        select w.id from hearth.bigfire_wishes w
        where w.status = 'ok' and w.profile_id is distinct from mine
          and not exists (select 1 from hearth.fire_deliveries d where d.mac_id = mac.id and d.wish_id = w.id)
          and not exists (select 1 from hearth.profiles p where p.id = w.profile_id and (p.blocked or p.fire_held))
        order by w.landed_count, random() limit room for update skip locked) x;
      insert into hearth.fire_deliveries (mac_id, wish_id) select mac.id, unnest(picked);
      update hearth.bigfire_wishes set landed_count = landed_count + 1 where id = any (picked);
    end if;
    update hearth.fire_macs set last_seen_at = now(), day = today, given = 2 - room + cardinality(picked) where id = mac.id;
  end if;
  return jsonb_build_object(
    'wishes', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', first_name, 'place', place, 'wish', wish, 'note', note))
                        from hearth.bigfire_wishes where id = any (picked)), '[]'::jsonb),
    'gone', coalesce((select jsonb_agg(h) from unnest(p_have) h
                      where shut or not exists (select 1 from hearth.bigfire_wishes w where w.id = h and w.status = 'ok')), '[]'::jsonb));
end;
$$;

/** Report a wish this Mac was given. It's gone for everybody until a person has looked at it. */
create function public.api_fire_report(p_key_hash text, p_wish uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  writer uuid;
begin
  if not exists (select 1 from hearth.fire_deliveries d join hearth.fire_macs m on m.id = d.mac_id
                 where m.key_hash = decode(p_key_hash, 'hex') and d.wish_id = p_wish) then
    perform hearth.fail('not_found');
  end if;
  update hearth.bigfire_wishes set status = 'held', held_why = 'report', held_code = null
  where id = p_wish and status in ('ok', 'pending') returning profile_id into writer;
  if found then
    update hearth.profiles set fire_held = true where id = writer;
    insert into hearth.reports (reporter_id, kind, target_id) values (null, 'bigfire_wish', p_wish::text);
  end if;
  return jsonb_build_object('reported', true);
end;
$$;

-- Only the Worker (secret key) may call these.
revoke all on all functions in schema hearth from public, anon, authenticated;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'api\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
  end loop;
end $$;
