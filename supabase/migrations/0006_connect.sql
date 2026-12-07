-- Hearth · 0006 · Connect my Mac
--   • the website makes a one-time code (10 minutes); the Mac trades it for a device key it keeps in its Keychain.
--     Only hashes of codes and keys are stored here.
--   • the Mac syncs with its key: your name, your circles, your missions. It can mark a mission opened and
--     disconnect itself; the website lists your Macs and can disconnect any of them.
--   • fix: wrong guesses now count toward rate limits. Raising an error rolled back the attempt counter with it,
--     so a failed guess was never counted. Lookups that can be guessed (invite preview, connect code) now answer
--     {"error": …} instead of raising; the Worker turns that into the right status.
-- New short codes: code_invalid, device_unknown.

/** A new connect code for this person (the Worker made it and sends its sha256 in hex). */
create function public.api_connect_start(p_uid uuid, p_code_hash text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  me hearth.profiles := hearth.me(p_uid);
  until timestamptz := now() + interval '10 minutes';
begin
  if not hearth.hit('connect-start:' || p_uid, 12, 3600) then raise exception 'slow_down'; end if;
  delete from hearth.connect_codes where profile_id = p_uid and (used_at is not null or expires_at < now());
  insert into hearth.connect_codes (code_hash, profile_id, expires_at) values (decode(p_code_hash, 'hex'), p_uid, until);
  return jsonb_build_object('expires_at', until);
end;
$$;

/** The Mac trades a code for a device. p_who: hashed address, so codes can't be guessed. */
create function public.api_connect_finish(p_code_hash text, p_token_hash text, p_label text default null, p_who text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.connect_codes;
  p hearth.profiles;
  d uuid;
begin
  if p_who is not null and not hearth.hit('connect:' || p_who, 12, 600) then raise exception 'slow_down'; end if;
  select * into c from hearth.connect_codes where code_hash = decode(p_code_hash, 'hex') for update;
  -- a wrong code is an answer, not an error, so the attempt above still counts toward the limit
  if not found or c.used_at is not null or c.expires_at < now() then return jsonb_build_object('error', 'code_invalid'); end if;
  p := hearth.me(c.profile_id);
  update hearth.connect_codes set used_at = now() where code_hash = c.code_hash;
  -- at most 5 Macs: connecting a sixth disconnects the one unused the longest
  if (select count(*) from hearth.devices where profile_id = p.id and revoked_at is null) >= 5 then
    update hearth.devices set revoked_at = now()
    where id = (select id from hearth.devices where profile_id = p.id and revoked_at is null
                order by coalesce(last_seen_at, created_at) limit 1);
  end if;
  insert into hearth.devices (profile_id, token_hash, label)
  values (p.id, decode(p_token_hash, 'hex'), hearth.clean(p_label, 60))
  returning id into d;
  return jsonb_build_object('device', d, 'name', p.name);
end;
$$;

create or replace function public.api_circle_preview(p_code text, p_who text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles;
begin
  if p_who is not null and not hearth.hit('preview:' || p_who, 60, 600) then raise exception 'slow_down'; end if;
  select * into c from hearth.circles where invite_code = lower(btrim(p_code));
  if not found or c.status = 'closed' then return jsonb_build_object('error', 'invite_not_found'); end if;
  return hearth.circle_card(c);
end;
$$;

/** The device for a key, if it's still connected (and its owner isn't blocked). */
create function hearth.device(p_token_hash text) returns hearth.devices
language plpgsql stable set search_path = '' as $$
declare d hearth.devices;
begin
  select * into d from hearth.devices where token_hash = decode(p_token_hash, 'hex') and revoked_at is null;
  if not found then perform hearth.fail('device_unknown'); end if;
  perform hearth.me(d.profile_id);
  return d;
end;
$$;

/** Everything the Mac needs: who you are, your circles, your missions (only yours). */
create function public.api_device_sync(p_token_hash text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  d hearth.devices := hearth.device(p_token_hash);
begin
  update hearth.devices set last_seen_at = now()
  where id = d.id and (last_seen_at is null or last_seen_at < now() - interval '5 minutes');
  return jsonb_build_object(
    'name', (select name from hearth.profiles where id = d.profile_id),
    'circles', coalesce((
      select jsonb_agg(hearth.circle_card(c) || jsonb_build_object('is_organizer', c.organizer_id = d.profile_id, 'has_wish', m.wish is not null)
                       order by c.exchange_at)
      from hearth.members m join hearth.circles c on c.id = m.circle_id
      where m.profile_id = d.profile_id and c.status <> 'closed'), '[]'::jsonb),
    'missions', public.api_my_missions(d.profile_id),
    'at', now());
end;
$$;

/** Opened on the Mac counts as opened (the organizer's count, and no drawing again). */
create function public.api_device_open(p_token_hash text, p_circle uuid, p_loop int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  d hearth.devices := hearth.device(p_token_hash);
begin
  return public.api_open_mission(d.profile_id, p_circle, p_loop);
end;
$$;

create function public.api_device_disconnect(p_token_hash text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  d hearth.devices := hearth.device(p_token_hash);
begin
  update hearth.devices set revoked_at = now() where id = d.id;
  return jsonb_build_object('disconnected', true);
end;
$$;

/** Your connected Macs, for the website. */
create function public.api_devices(p_uid uuid) returns jsonb
language plpgsql security definer stable set search_path = '' as $$
begin
  perform hearth.me(p_uid);
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', id, 'label', label, 'created_at', created_at, 'last_seen_at', last_seen_at)
                     order by created_at desc)
    from hearth.devices where profile_id = p_uid and revoked_at is null), '[]'::jsonb);
end;
$$;

create function public.api_device_revoke(p_uid uuid, p_device uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform hearth.me(p_uid);
  update hearth.devices set revoked_at = now() where id = p_device and profile_id = p_uid and revoked_at is null;
  if not found then perform hearth.fail('not_found'); end if;
  return jsonb_build_object('disconnected', true);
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
