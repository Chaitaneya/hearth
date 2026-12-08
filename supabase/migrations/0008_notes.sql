-- Hearth · 0008 · notes from your Secret Santa, "I have their gift", and muting
--   • a Santa writes one short note a day to each giftee (150 characters). It arrives the next morning at 7
--     (the circle's time), never straight away, so timing can't give anyone away. Until then it can be changed.
--   • notes stop at the exchange. No replies: the giftee can't answer, so the Santa stays a secret.
--   • the giftee can mute a Santa (per loop): their notes disappear, the Santa is told notes are off, and a
--     muted Santa is never revealed on exchange day. The giftee can turn notes back on.
--   • the giftee can report a note: it's hidden at once and kept for review.
--   • a Santa ticks "I have their gift"; the organizer sees how many gifts are ready (a count, never whose).
-- New short codes: notes_closed, notes_off, note_required, notes_paused.

-- notes are found by sender too (today's note, waiting to go)
create index notes_santa_idx on hearth.notes (circle_id, santa_id, giftee_id, deliver_at);

/** The reveal leaves muted Santas out: someone who asked for quiet never has that Santa revealed. */
create or replace function hearth.santas_json(c hearth.circles, p_uid uuid) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(
           case when not a.muted and (c.reveal_style = 'everyone' or (me.reveal_ok is true and s.reveal_ok is true))
                then jsonb_build_object('loop', a.loop, 'name', s.display_name)
                else jsonb_build_object('loop', a.loop, 'hidden', true) end
           order by a.loop), '[]'::jsonb)
  from hearth.assignments a
  join hearth.members s  on s.circle_id = a.circle_id and s.profile_id = a.santa_id
  join hearth.members me on me.circle_id = a.circle_id and me.profile_id = a.giftee_id
  where a.circle_id = c.id and a.giftee_id = p_uid;
$$;

/** Notes this person has received in a circle: delivered, passed the checks, from a Santa they haven't muted. */
create function hearth.notes_json(p_circle uuid, p_uid uuid) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'loop', a.loop, 'body', n.body, 'at', n.deliver_at)
                            order by n.deliver_at desc, n.id), '[]'::jsonb)
  from hearth.notes n
  join hearth.assignments a on a.circle_id = n.circle_id and a.santa_id = n.santa_id and a.giftee_id = n.giftee_id
  where n.circle_id = p_circle and n.giftee_id = p_uid and n.status = 'ok' and n.deliver_at <= now() and not a.muted;
$$;

-- Missions now carry, per mission: gift_ready, notes_off (your giftee turned notes off) and note_today (the note
-- waiting to go, if any). Per circle: notes (the ones you've received) and muted_loops (Santas you muted).
create or replace function public.api_my_missions(p_uid uuid) returns jsonb
language plpgsql security definer stable set search_path = '' as $$
begin
  perform hearth.me(p_uid);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'circle', hearth.circle_card(c),
      'missions', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'loop', a.loop, 'opened', a.opened_at is not null, 'giftee', hearth.giftee_json(g),
                 'gift_ready', a.gift_ready_at is not null,
                 'notes_off', a.muted,
                 'note_today', (select jsonb_build_object('body', n.body, 'deliver_at', n.deliver_at)
                                from hearth.notes n
                                where n.circle_id = a.circle_id and n.santa_id = a.santa_id and n.giftee_id = a.giftee_id
                                  and n.deliver_at > now()
                                order by n.created_at desc limit 1))
               order by a.loop)
        from hearth.assignments a
        join hearth.members g on g.circle_id = a.circle_id and g.profile_id = a.giftee_id
        where a.circle_id = c.id and a.santa_id = p_uid), '[]'::jsonb),
      'chose_mystery', c.reveal_style = 'both_agree' and m.reveal_ok is not true,
      'notes', hearth.notes_json(c.id, p_uid),
      'muted_loops', coalesce((select jsonb_agg(a.loop order by a.loop) from hearth.assignments a
                               where a.circle_id = c.id and a.giftee_id = p_uid and a.muted), '[]'::jsonb)
    ) || case when c.status = 'revealed' then jsonb_build_object('santas', hearth.santas_json(c, p_uid)) else '{}'::jsonb end
    order by c.exchange_at)
    from hearth.circles c
    join hearth.members m on m.circle_id = c.id and m.profile_id = p_uid
    where c.status in ('drawn', 'revealed')), '[]'::jsonb);
end;
$$;

/**
 * Write (or change) today's note to your giftee in one loop. p_status: what the Worker's checks decided.
 * "Today" is the circle's day; the note arrives tomorrow at 7 in the morning, or at the exchange if that's sooner.
 */
create function public.api_send_note(p_uid uuid, p_circle uuid, p_loop int, p_body text, p_status text default 'ok') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles;
  a hearth.assignments;
  body text := hearth.clean(p_body, 150);
  today date;
  arrive timestamptz;
  n hearth.notes;
begin
  perform hearth.me(p_uid);
  if hearth.flag_on('notes_paused') then perform hearth.fail('notes_paused'); end if;
  if not hearth.hit('note:' || p_uid, 30, 3600) then raise exception 'slow_down'; end if;
  select * into c from hearth.circles where id = p_circle for share;
  if not found then perform hearth.fail('not_found'); end if;
  select * into a from hearth.assignments where circle_id = c.id and loop = p_loop and santa_id = p_uid;
  if not found then perform hearth.fail('not_found'); end if;
  if c.status <> 'drawn' or c.exchange_at <= now() then perform hearth.fail('notes_closed'); end if;
  if a.muted then perform hearth.fail('notes_off'); end if;
  if body is null then perform hearth.fail('note_required'); end if;

  today := (now() at time zone c.timezone)::date;
  arrive := least(((today + 1) + time '07:00') at time zone c.timezone, c.exchange_at);
  insert into hearth.notes as x (circle_id, santa_id, giftee_id, body, status, sent_on, deliver_at)
  values (c.id, p_uid, a.giftee_id, body, p_status::hearth.text_status, today, arrive)
  on conflict (circle_id, santa_id, giftee_id, sent_on) do update
    set body = excluded.body, status = excluded.status, created_at = now()
    where x.deliver_at > now()
  returning * into n;
  if not found then perform hearth.fail('notes_closed'); end if;      -- today's note already arrived (exchange day)
  return jsonb_build_object('body', n.body, 'deliver_at', n.deliver_at);
end;
$$;

/** The giftee turns notes from one of their Santas off (or back on). They never learn who it is. */
create function public.api_mute_notes(p_uid uuid, p_circle uuid, p_loop int, p_muted boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform hearth.me(p_uid);
  update hearth.assignments set muted = coalesce(p_muted, false)
  where circle_id = p_circle and loop = p_loop and giftee_id = p_uid;
  if not found then perform hearth.fail('not_found'); end if;
  return jsonb_build_object('muted', coalesce(p_muted, false));
end;
$$;

/** The giftee reports a note: hidden at once, kept for review. */
create function public.api_report_note(p_uid uuid, p_note uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform hearth.me(p_uid);
  update hearth.notes set status = 'held' where id = p_note and giftee_id = p_uid;
  if not found then perform hearth.fail('not_found'); end if;
  insert into hearth.reports (reporter_id, kind, target_id) values (p_uid, 'note', p_note::text)
  on conflict (reporter_id, kind, target_id) do nothing;
  return jsonb_build_object('reported', true);
end;
$$;

/** A Santa ticks (or unticks) "I have their gift". */
create function public.api_gift_ready(p_uid uuid, p_circle uuid, p_loop int, p_ready boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform hearth.me(p_uid);
  update hearth.assignments set gift_ready_at = case when p_ready then coalesce(gift_ready_at, now()) end
  where circle_id = p_circle and loop = p_loop and santa_id = p_uid;
  if not found then perform hearth.fail('not_found'); end if;
  return jsonb_build_object('ready', coalesce(p_ready, false));
end;
$$;

-- ───────── the same from a connected Mac ─────────

create function public.api_device_note(p_token_hash text, p_circle uuid, p_loop int, p_body text, p_status text default 'ok') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare d hearth.devices := hearth.device(p_token_hash);
begin
  return public.api_send_note(d.profile_id, p_circle, p_loop, p_body, p_status);
end;
$$;

create function public.api_device_mute(p_token_hash text, p_circle uuid, p_loop int, p_muted boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare d hearth.devices := hearth.device(p_token_hash);
begin
  return public.api_mute_notes(d.profile_id, p_circle, p_loop, p_muted);
end;
$$;

create function public.api_device_ready(p_token_hash text, p_circle uuid, p_loop int, p_ready boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare d hearth.devices := hearth.device(p_token_hash);
begin
  return public.api_gift_ready(d.profile_id, p_circle, p_loop, p_ready);
end;
$$;

-- ───────── the organizer: how many gifts are ready (a count, never whose) ─────────

create or replace function public.api_my_circle(p_uid uuid, p_circle uuid) returns jsonb
language plpgsql security definer stable set search_path = '' as $$
declare
  c hearth.circles;
  m hearth.members;
  out jsonb;
begin
  perform hearth.me(p_uid);
  select * into c from hearth.circles where id = p_circle;
  if not found then perform hearth.fail('not_found'); end if;
  select * into m from hearth.members where circle_id = c.id and profile_id = p_uid;
  if not found and c.organizer_id is distinct from p_uid then perform hearth.fail('not_found'); end if;
  out := jsonb_build_object('circle', hearth.circle_card(c), 'invite_code', c.invite_code,
                            'organizer', c.organizer_id = p_uid, 'me', case when m.profile_id is null then null else hearth.member_json(m) end,
                            'draw_waiting', c.draw_waiting, 'min_people', 2 * c.gifts_per_person + 1);
  if c.organizer_id = p_uid then
    -- who joined and whether they've written a wish yet; never the wish itself, never who has whom
    out := out || jsonb_build_object('people', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.profile_id, 'name', x.display_name, 'has_wish', x.wish is not null,
                                          'joined_at', x.joined_at, 'is_me', x.profile_id = p_uid) order by x.joined_at)
      from hearth.members x where x.circle_id = c.id), '[]'::jsonb),
      -- after the draw: how many have opened their mission, and how many gifts are ready (counts only)
      'opened', (select count(distinct santa_id) from hearth.assignments where circle_id = c.id and opened_at is not null),
      'gifts_ready', (select count(*) from hearth.assignments where circle_id = c.id and gift_ready_at is not null),
      'gifts_total', (select count(*) from hearth.assignments where circle_id = c.id),
      'can_redraw', c.status = 'drawn' and not exists (select 1 from hearth.assignments where circle_id = c.id and opened_at is not null));
  end if;
  return out;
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
