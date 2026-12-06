-- Hearth · 0002 · circles: start one, preview it from an invite link, join (or edit your answers),
-- leave, and the organizer's tools. Same rules as 0001: everything is a `public.api_*` function that
-- only the Worker (service_role) may call. Errors raise short codes the website turns into cat lines:
--   22023 'code'  → something the person can fix (bad input, not allowed right now)
--   P0001 'slow_down' → rate limited

-- ───────── helpers ─────────

create function hearth.fail(code text) returns void
language plpgsql set search_path = '' as $$
begin
  raise exception '%', code using errcode = '22023';
end;
$$;

create function hearth.flag_on(k text) returns boolean
language sql stable set search_path = '' as $$
  select coalesce((select enabled from hearth.flags where key = k), false);
$$;

/** A friendly invite code: ember-otter-4821. */
create function hearth.new_invite_code() returns text
language plpgsql set search_path = '' as $$
declare
  a text[] := array['ember','cocoa','frost','maple','cedar','holly','plum','comet','aurora','mitten','cinder','lantern',
                    'cookie','velvet','pine','candle','sleigh','tinsel','wool','honey','starry','snowy','merry','cozy'];
  b text[] := array['otter','fox','robin','owl','hare','seal','deer','wren','lynx','bear','moose','finch',
                    'badger','marten','puffin','reindeer','kitten','pony','lamb','bunny','sparrow','beaver','yak','swan'];
  code text;
  n int := 0;
begin
  loop
    code := a[1 + floor(random() * array_length(a, 1))::int] || '-' || b[1 + floor(random() * array_length(b, 1))::int]
            || '-' || lpad(floor(random() * 10000)::int::text, 4, '0');
    exit when not exists (select 1 from hearth.circles where invite_code = code);
    n := n + 1;
    if n > 20 then perform hearth.fail('try_again'); end if;
  end loop;
  return code;
end;
$$;

create function hearth.valid_timezone(tz text) returns boolean
language plpgsql stable set search_path = '' as $$
begin
  perform now() at time zone tz;
  return char_length(tz) between 1 and 64;
exception when others then
  return false;
end;
$$;

/** The profile behind a sign-in, or a clear error. */
create function hearth.me(p_uid uuid) returns hearth.profiles
language plpgsql stable set search_path = '' as $$
declare
  p hearth.profiles;
begin
  select * into p from hearth.profiles where id = p_uid;
  if not found then perform hearth.fail('no_profile'); end if;
  if p.blocked then perform hearth.fail('blocked'); end if;
  return p;
end;
$$;

/**
 * Check the dates and money of a circle; returns the draw time to use.
 * Default draw: 3 days before the exchange (2 if that's too close to now). Names are drawn at least an hour
 * from now and at least 2 days before the exchange, so there's time to join and time to buy a gift.
 * On edits (p_old_*), unchanged dates are kept as they are, so renaming a circle the day before the draw works.
 */
create function hearth.check_circle(p_exchange_at timestamptz, p_timezone text, p_draw_at timestamptz,
                                    p_budget_amount int, p_budget_currency text, p_reveal text,
                                    p_old_exchange timestamptz default null, p_old_draw timestamptz default null)
returns timestamptz
language plpgsql stable set search_path = '' as $$
declare
  season_end timestamptz := coalesce((select (value #>> '{}')::timestamptz from hearth.flags where key = 'season_ends'), '2027-01-15');
  same boolean := p_old_exchange is not null and p_exchange_at = p_old_exchange
                  and (p_draw_at is null or p_draw_at = p_old_draw);
  draw timestamptz;
begin
  if not hearth.valid_timezone(p_timezone) then perform hearth.fail('bad_timezone'); end if;
  if same then
    draw := p_old_draw;
  else
    if p_exchange_at < now() + interval '60 hours' then perform hearth.fail('exchange_too_soon'); end if;
    if p_exchange_at > season_end then perform hearth.fail('exchange_too_late'); end if;
    draw := coalesce(p_draw_at, case when p_exchange_at - interval '3 days' >= now() + interval '12 hours'
                                     then p_exchange_at - interval '3 days' else p_exchange_at - interval '2 days' end);
    if draw > p_exchange_at - interval '2 days' then perform hearth.fail('draw_too_late'); end if;
    if draw < now() + interval '1 hour' then perform hearth.fail('draw_too_soon'); end if;
  end if;
  if (p_budget_amount is null) <> (p_budget_currency is null) then perform hearth.fail('bad_budget'); end if;
  if p_budget_amount is not null and (p_budget_amount < 0 or p_budget_amount > 10000000) then perform hearth.fail('bad_budget'); end if;
  if p_reveal not in ('everyone', 'both_agree') then perform hearth.fail('bad_reveal'); end if;
  return draw;
end;
$$;

/** What a circle looks like to anyone holding its link (no wishes, no emails, no who-has-whom). */
create function hearth.circle_card(c hearth.circles) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'id', c.id,
    'name', c.name,
    'organizer', (select name from hearth.profiles where id = c.organizer_id),
    'members', (select count(*) from hearth.members m where m.circle_id = c.id),
    'gifts', c.gifts_per_person,
    'exchange_at', c.exchange_at,
    'draw_at', c.draw_at,
    'timezone', c.timezone,
    'budget_amount', c.budget_amount,
    'budget_currency', c.budget_currency,
    'reveal', c.reveal_style,
    'status', c.status
  );
$$;

create function hearth.member_json(m hearth.members) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'display_name', m.display_name, 'wish', m.wish, 'wish_status', m.wish_status, 'likes', to_jsonb(m.likes),
    'dislikes', to_jsonb(m.dislikes), 'wishlist_url', m.wishlist_url, 'linkedin', m.linkedin, 'x', m.x_handle,
    'instagram', m.instagram, 'reveal_ok', m.reveal_ok, 'joined_at', m.joined_at
  );
$$;

-- ───────── start a circle ─────────

create function public.api_create_circle(
  p_uid uuid, p_name text, p_gifts int, p_exchange_at timestamptz, p_timezone text,
  p_draw_at timestamptz default null, p_budget_amount int default null, p_budget_currency text default null,
  p_reveal text default 'everyone'
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  me hearth.profiles := hearth.me(p_uid);
  nm text := hearth.clean(p_name, 60);
  draw timestamptz;
  c hearth.circles;
begin
  if hearth.flag_on('signups_paused') then perform hearth.fail('paused'); end if;
  if not hearth.hit('create:' || p_uid, 6, 3600) then raise exception 'slow_down'; end if;
  if nm is null then perform hearth.fail('name_required'); end if;
  if p_gifts not between 1 and 3 then perform hearth.fail('bad_gifts'); end if;
  if (select count(*) from hearth.circles where organizer_id = p_uid and status in ('open', 'drawn')) >= 5 then
    perform hearth.fail('too_many_circles');
  end if;
  draw := hearth.check_circle(p_exchange_at, p_timezone, p_draw_at, p_budget_amount, upper(p_budget_currency), p_reveal);

  insert into hearth.circles (name, organizer_id, invite_code, gifts_per_person, exchange_at, timezone, draw_at,
                              budget_amount, budget_currency, reveal_style)
  values (nm, p_uid, hearth.new_invite_code(), p_gifts, p_exchange_at, p_timezone, draw,
          p_budget_amount, upper(p_budget_currency), p_reveal::hearth.reveal_style)
  returning * into c;

  -- the organizer plays too (they write their own wish on the join page next)
  insert into hearth.members (circle_id, profile_id, display_name) values (c.id, p_uid, coalesce(me.name, 'Organizer'));

  return hearth.circle_card(c) || jsonb_build_object('invite_code', c.invite_code);
end;
$$;

-- ───────── the invite link ─────────

-- p_who: a hash of the visitor's IP from the Worker, so invite codes can't be guessed in bulk.
create function public.api_circle_preview(p_code text, p_who text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles;
begin
  if p_who is not null and not hearth.hit('preview:' || p_who, 60, 600) then raise exception 'slow_down'; end if;
  select * into c from hearth.circles where invite_code = lower(btrim(p_code));
  if not found or c.status = 'closed' then perform hearth.fail('invite_not_found'); end if;
  return hearth.circle_card(c);
end;
$$;

-- ───────── join (or edit your answers) ─────────

create function public.api_join_circle(
  p_uid uuid, p_code text, p_display_name text, p_wish text default null,
  p_likes text[] default '{}', p_dislikes text[] default '{}', p_wishlist text default null,
  p_linkedin text default null, p_x text default null, p_instagram text default null,
  p_reveal_ok boolean default null, p_wish_status text default 'pending'
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  me hearth.profiles := hearth.me(p_uid);
  c hearth.circles;
  m hearth.members;
  nm text := hearth.clean(p_display_name, 40);
  w text := hearth.clean(p_wish, 280);
  existing boolean;
begin
  if not hearth.hit('join:' || p_uid, 30, 3600) then raise exception 'slow_down'; end if;
  select * into c from hearth.circles where invite_code = lower(btrim(p_code));
  if not found or c.status = 'closed' then perform hearth.fail('invite_not_found'); end if;
  existing := exists (select 1 from hearth.members where circle_id = c.id and profile_id = p_uid);
  if not existing then
    if hearth.flag_on('signups_paused') then perform hearth.fail('paused'); end if;
    if c.status <> 'open' then perform hearth.fail('circle_drawn'); end if;
    if (select count(*) from hearth.members where circle_id = c.id) >= 2000 then perform hearth.fail('circle_full'); end if;
  end if;
  if nm is null then perform hearth.fail('name_required'); end if;
  if cardinality(p_likes) > 3 or cardinality(p_dislikes) > 3 then perform hearth.fail('too_many_chips'); end if;
  if exists (select 1 from unnest(coalesce(p_likes, '{}') || coalesce(p_dislikes, '{}')) x
             where x is null or char_length(btrim(x)) not between 1 and 24) then perform hearth.fail('bad_chip'); end if;

  insert into hearth.members as mm (circle_id, profile_id, display_name, wish, wish_status, likes, dislikes,
                                    wishlist_url, linkedin, x_handle, instagram, reveal_ok)
  values (c.id, p_uid, nm, w, p_wish_status::hearth.text_status, coalesce(p_likes, '{}'), coalesce(p_dislikes, '{}'),
          nullif(btrim(p_wishlist), ''), nullif(btrim(p_linkedin), ''), nullif(btrim(p_x), ''), nullif(btrim(p_instagram), ''), p_reveal_ok)
  on conflict (circle_id, profile_id) do update set
    display_name = excluded.display_name, wish = excluded.wish,
    wish_status = case when mm.wish is distinct from excluded.wish then excluded.wish_status else mm.wish_status end,
    likes = excluded.likes, dislikes = excluded.dislikes, wishlist_url = excluded.wishlist_url,
    linkedin = excluded.linkedin, x_handle = excluded.x_handle, instagram = excluded.instagram, reveal_ok = excluded.reveal_ok
  returning * into m;

  if me.name is null then update hearth.profiles set name = nm where id = p_uid; end if;
  return jsonb_build_object('circle', hearth.circle_card(c), 'me', hearth.member_json(m), 'joined', not existing);
end;
$$;

-- ───────── my circle (members see their own answers; the organizer also sees who joined) ─────────

create function public.api_my_circle(p_uid uuid, p_circle uuid) returns jsonb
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
                            'organizer', c.organizer_id = p_uid, 'me', case when m.profile_id is null then null else hearth.member_json(m) end);
  if c.organizer_id = p_uid then
    -- who joined and whether they've written a wish yet; never the wish itself, never who has whom
    out := out || jsonb_build_object('people', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.profile_id, 'name', x.display_name, 'has_wish', x.wish is not null,
                                          'joined_at', x.joined_at, 'is_me', x.profile_id = p_uid) order by x.joined_at)
      from hearth.members x where x.circle_id = c.id), '[]'::jsonb));
  end if;
  return out;
end;
$$;

-- ───────── leave ─────────

create function public.api_leave_circle(p_uid uuid, p_circle uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles;
begin
  perform hearth.me(p_uid);
  select * into c from hearth.circles where id = p_circle;
  if not found then perform hearth.fail('not_found'); end if;
  if c.organizer_id = p_uid then perform hearth.fail('organizer_cannot_leave'); end if;
  if c.status <> 'open' then perform hearth.fail('circle_drawn'); end if;   -- after the draw: leaving repairs loops (later)
  delete from hearth.members where circle_id = c.id and profile_id = p_uid;
  if not found then perform hearth.fail('not_found'); end if;
  return jsonb_build_object('left', true);
end;
$$;

-- ───────── organizer tools ─────────

create function hearth.organized(p_uid uuid, p_circle uuid) returns hearth.circles
language plpgsql stable set search_path = '' as $$
declare
  c hearth.circles;
begin
  perform hearth.me(p_uid);
  select * into c from hearth.circles where id = p_circle;
  if not found or c.organizer_id is distinct from p_uid then perform hearth.fail('not_organizer'); end if;
  return c;
end;
$$;

create function public.api_update_circle(
  p_uid uuid, p_circle uuid, p_name text, p_gifts int, p_exchange_at timestamptz, p_timezone text,
  p_draw_at timestamptz default null, p_budget_amount int default null, p_budget_currency text default null,
  p_reveal text default 'everyone'
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles := hearth.organized(p_uid, p_circle);
  nm text := hearth.clean(p_name, 60);
  draw timestamptz;
begin
  if c.status <> 'open' then perform hearth.fail('circle_drawn'); end if;   -- settings lock at the draw
  if nm is null then perform hearth.fail('name_required'); end if;
  if p_gifts not between 1 and 3 then perform hearth.fail('bad_gifts'); end if;
  draw := hearth.check_circle(p_exchange_at, p_timezone, p_draw_at, p_budget_amount, upper(p_budget_currency), p_reveal,
                             c.exchange_at, c.draw_at);
  update hearth.circles set name = nm, gifts_per_person = p_gifts, exchange_at = p_exchange_at, timezone = p_timezone,
    draw_at = draw, budget_amount = p_budget_amount, budget_currency = upper(p_budget_currency),
    reveal_style = p_reveal::hearth.reveal_style
  where id = c.id returning * into c;
  return hearth.circle_card(c) || jsonb_build_object('invite_code', c.invite_code);
end;
$$;

create function public.api_new_invite(p_uid uuid, p_circle uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles := hearth.organized(p_uid, p_circle);
  code text := hearth.new_invite_code();
begin
  update hearth.circles set invite_code = code where id = c.id;
  return jsonb_build_object('invite_code', code);
end;
$$;

create function public.api_remove_member(p_uid uuid, p_circle uuid, p_member uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles := hearth.organized(p_uid, p_circle);
begin
  if p_member = p_uid then perform hearth.fail('organizer_cannot_leave'); end if;
  if c.status <> 'open' then perform hearth.fail('circle_drawn'); end if;
  delete from hearth.members where circle_id = c.id and profile_id = p_member;
  if not found then perform hearth.fail('not_found'); end if;
  return jsonb_build_object('removed', true);
end;
$$;

create function public.api_delete_circle(p_uid uuid, p_circle uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles := hearth.organized(p_uid, p_circle);
begin
  delete from hearth.circles where id = c.id;
  return jsonb_build_object('deleted', true);
end;
$$;

-- ───────── lock the new functions down (same as 0001) ─────────

revoke all on all functions in schema hearth from public, anon, authenticated;
do $$
declare
  f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'api\_%'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
  end loop;
end;
$$;
