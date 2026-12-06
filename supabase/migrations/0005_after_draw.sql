-- Hearth · 0005 · after the draw (plan/02-draw-rules.md)
--   • leaving (or being removed, or deleting your account) mends each loop: A → (leaver) → B becomes A → B.
--     If A → B would break a rule, A trades with another link in that loop, preferring someone who hasn't
--     opened their mission yet. Whoever's mission changed sees a freshly wrapped one.
--   • latecomers slot in next to someone who hasn't opened their mission: S → G becomes S → new → G,
--     once per loop. Nobody who may have started shopping is affected.
--   • everyone can still write or change their wish after the draw (their Santa sees the newest one). Saving
--     answers again is now a plain update, so the draw guard from 0004 no longer mistakes it for a join.
--   • small fixes: /api/health shows each flag's value (the season's end date was showing as `true`).
-- New short codes: circle_too_small, cant_slot_in.

-- ───────── mending loops ─────────

/** Would santa → giftee in loop `p_loop` break a rule, given everything else in this circle's draw? */
create function hearth.link_ok(p_circle uuid, p_loop int, santa uuid, giftee uuid) returns boolean
language sql stable set search_path = '' as $$
  select santa <> giftee
     -- the same person twice, or a swap, across loops
     and not exists (select 1 from hearth.assignments x where x.circle_id = p_circle and x.loop <> p_loop
                     and ((x.santa_id = santa and x.giftee_id = giftee) or (x.santa_id = giftee and x.giftee_id = santa)))
     -- a swap inside this loop
     and not exists (select 1 from hearth.assignments x where x.circle_id = p_circle and x.loop = p_loop
                     and x.santa_id = giftee and x.giftee_id = santa);
$$;

/** Take one person out of one loop and close the gap. */
create function hearth.unlink(p_circle uuid, p_loop int, p_who uuid) returns void
language plpgsql volatile set search_path = '' as $$
declare
  a uuid; b uuid;
  l record;
begin
  select santa_id into a from hearth.assignments where circle_id = p_circle and loop = p_loop and giftee_id = p_who;
  select giftee_id into b from hearth.assignments where circle_id = p_circle and loop = p_loop and santa_id = p_who;
  delete from hearth.assignments where circle_id = p_circle and loop = p_loop and (santa_id = p_who or giftee_id = p_who);
  if a is null or b is null then return; end if;
  if hearth.link_ok(p_circle, p_loop, a, b) then
    insert into hearth.assignments (circle_id, loop, santa_id, giftee_id) values (p_circle, p_loop, a, b);
    return;
  end if;
  -- A → B breaks a rule: trade with another link C → D in this loop, so A → D and C → B.
  -- (Neither new link can clash with the other, so both are checked before anything changes.)
  for l in select x.santa_id as c, x.giftee_id as d from hearth.assignments x
           where x.circle_id = p_circle and x."loop" = p_loop        -- quoted: LOOP ends a FOR query
           order by (x.opened_at is not null), random() loop
    continue when l.c = b or l.d = a;
    if hearth.link_ok(p_circle, p_loop, a, l.d) and hearth.link_ok(p_circle, p_loop, l.c, b) then
      -- C's mission changes, so it arrives freshly wrapped
      update hearth.assignments set giftee_id = b, opened_at = null, gift_ready_at = null
      where circle_id = p_circle and loop = p_loop and santa_id = l.c;
      insert into hearth.assignments (circle_id, loop, santa_id, giftee_id) values (p_circle, p_loop, a, l.d);
      return;
    end if;
  end loop;
  perform hearth.fail('cant_mend');
end;
$$;

/**
 * Draw this circle again, keeping as many of the old missions as possible: opened ones first (someone may have
 * shopped), then the rest, and each kept mission keeps its number ("mission 1 of 2"). `p_old` comes from
 * hearth.missions_now. With p_strict, gives up (returns false) unless every opened mission survives. For tiny
 * circles, where the rules are too tight to mend link by link.
 */
create function hearth.redraw_keeping(p_circle uuid, p_old jsonb, p_strict boolean) returns boolean
language plpgsql volatile set search_path = '' as $$
declare
  ids uuid[]; n int; g int;
  nxt int[]; best int[]; sigma int[];
  score int; best_score int := -1; kept int; best_kept int := 0; need int;
  t int; k int; i int; key text; tries int;
begin
  select array_agg(profile_id order by joined_at, profile_id) into ids from hearth.members where circle_id = p_circle;
  n := cardinality(ids);
  g := (select gifts_per_person from hearth.circles where id = p_circle);
  need := (select count(*) from jsonb_each(p_old) e
           where e.value ->> 'at' is not null and split_part(e.key, '>', 1)::uuid = any(ids) and split_part(e.key, '>', 2)::uuid = any(ids));
  tries := greatest(40, least(400, 20000 / greatest(n, 1)));
  for t in 1..tries loop
    nxt := hearth.draw_rings(n, g);
    kept := 0; score := 0;
    for k in 1..g loop
      for i in 1..n loop
        key := ids[i]::text || '>' || ids[nxt[(k - 1) * n + i]]::text;
        if p_old ? key then
          score := score + 1;
          if p_old -> key ->> 'at' is not null then kept := kept + 1; score := score + 1000; end if;
        end if;
      end loop;
    end loop;
    if score > best_score then best := nxt; best_score := score; best_kept := kept; end if;
    exit when best_kept = need and t >= 20;
  end loop;
  if p_strict and best_kept < need then return false; end if;
  -- number the new loops so kept missions keep their old numbers (opened ones count most)
  select v.p[1:g] into sigma
  from (values (array[1,2,3]), (array[1,3,2]), (array[2,1,3]), (array[2,3,1]), (array[3,1,2]), (array[3,2,1])) v(p)
  where (select bool_and(x <= g) from unnest(v.p[1:g]) x)
  order by (select sum(case when (p_old -> (ids[ix]::text || '>' || ids[best[(lp - 1) * n + ix]]::text) ->> 'loop')::int = v.p[lp]
                            then case when p_old -> (ids[ix]::text || '>' || ids[best[(lp - 1) * n + ix]]::text) ->> 'at' is not null then 1000 else 1 end
                            else 0 end)
            from generate_series(1, g) as gl(lp), generate_series(1, n) as gi(ix)) desc nulls last
  limit 1;
  delete from hearth.assignments where circle_id = p_circle;
  insert into hearth.assignments (circle_id, loop, santa_id, giftee_id, opened_at)
  select p_circle, sigma[lp], ids[ix], ids[best[(lp - 1) * n + ix]],
         (p_old -> (ids[ix]::text || '>' || ids[best[(lp - 1) * n + ix]]::text) ->> 'at')::timestamptz
  from generate_series(1, g) as gl(lp), generate_series(1, n) as gi(ix);
  return true;
end;
$$;

/** "santa>giftee" → {loop, at: when it was opened or null}, for every mission in a circle right now. */
create function hearth.missions_now(p_circle uuid) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_object_agg(santa_id::text || '>' || giftee_id::text, jsonb_build_object('loop', loop, 'at', opened_at)), '{}'::jsonb)
  from hearth.assignments where circle_id = p_circle;
$$;

/** Someone leaves a drawn circle: mend every loop, then let them go. The circle row must be locked. */
create function hearth.mend_out(p_circle uuid, p_who uuid) returns void
language plpgsql volatile set search_path = '' as $$
declare
  g int := (select gifts_per_person from hearth.circles where id = p_circle);
  old jsonb := hearth.missions_now(p_circle);
  k int;
  tight boolean := false;
begin
  if (select count(*) from hearth.members where circle_id = p_circle) - 1 < 2 * g + 1 then
    perform hearth.fail('circle_too_small');
  end if;
  perform set_config('hearth.mending', 'on', true);
  begin
    for k in 1..g loop perform hearth.unlink(p_circle, k, p_who); end loop;
  exception when sqlstate '22023' then
    if sqlerrm <> 'cant_mend' then raise; end if;
    tight := true;                                                  -- (everything in this block was undone)
  end;
  delete from hearth.members where circle_id = p_circle and profile_id = p_who;
  if tight then perform hearth.redraw_keeping(p_circle, old, false); end if;
  perform set_config('hearth.mending', 'off', true);
  perform hearth.check_draw(p_circle);
end;
$$;

/** A latecomer (already added as a member) slots into every loop next to someone who hasn't opened theirs. */
create function hearth.mend_in(p_circle uuid, p_who uuid) returns void
language plpgsql volatile set search_path = '' as $$
declare
  g int := (select gifts_per_person from hearth.circles where id = p_circle);
  old jsonb := hearth.missions_now(p_circle);
  k int;
  l record;
  placed boolean;
begin
  begin
    for k in 1..g loop
      placed := false;
      for l in select x.santa_id as s, x.giftee_id as t from hearth.assignments x
               where x.circle_id = p_circle and x."loop" = k and x.opened_at is null and x.santa_id <> p_who
               order by random() loop
        if hearth.link_ok(p_circle, k, l.s, p_who) and hearth.link_ok(p_circle, k, p_who, l.t) then
          delete from hearth.assignments where circle_id = p_circle and loop = k and santa_id = l.s;
          insert into hearth.assignments (circle_id, loop, santa_id, giftee_id) values (p_circle, k, l.s, p_who), (p_circle, k, p_who, l.t);
          placed := true;
          exit;
        end if;
      end loop;
      if not placed then perform hearth.fail('cant_mend'); end if;
    end loop;
  exception when sqlstate '22023' then
    if sqlerrm <> 'cant_mend' then raise; end if;
    -- too tight to slot in link by link: draw again, but only if every opened mission stays exactly as it is
    if not hearth.redraw_keeping(p_circle, old, true) then perform hearth.fail('cant_slot_in'); end if;
  end;
  perform hearth.check_draw(p_circle);
end;
$$;

-- ───────── the guards know about mending ─────────

create or replace function hearth.members_guard() returns trigger
language plpgsql set search_path = '' as $$
declare
  st hearth.circle_status;
begin
  -- wait for a draw in progress on this circle (and make a draw wait for us)
  select status into st from hearth.circles where id = coalesce(new.circle_id, old.circle_id) for share;
  if not found or st = 'open' then return coalesce(new, old); end if;   -- open, or the whole circle is being deleted
  if current_setting('hearth.mending', true) = 'on' then return coalesce(new, old); end if;   -- loops are being mended
  if tg_op = 'INSERT' then perform hearth.fail('circle_drawn'); end if;
  if not exists (select 1 from hearth.profiles where id = old.profile_id) then return old; end if;
  perform hearth.fail('circle_drawn');
  return null;
end;
$$;

/** Deleting an account mends the loops of every drawn circle it was in first (best effort: a circle that
 *  would become too small keeps a gap rather than blocking the deletion). */
create function hearth.profile_leaving() returns trigger
language plpgsql set search_path = '' as $$
declare
  c record;
begin
  for c in select m.circle_id from hearth.members m join hearth.circles x on x.id = m.circle_id
           where m.profile_id = old.id and x.status = 'drawn' loop
    begin
      perform 1 from hearth.circles where id = c.circle_id for update;
      perform hearth.mend_out(c.circle_id, old.id);
    exception when others then
      null;
    end;
  end loop;
  return old;
end;
$$;
create trigger profile_leaving before delete on hearth.profiles
  for each row execute function hearth.profile_leaving();

-- ───────── leaving and removing, before or after the draw ─────────

create or replace function public.api_leave_circle(p_uid uuid, p_circle uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles;
begin
  perform hearth.me(p_uid);
  select * into c from hearth.circles where id = p_circle for update;
  if not found then perform hearth.fail('not_found'); end if;
  if c.organizer_id = p_uid then perform hearth.fail('organizer_cannot_leave'); end if;
  if not exists (select 1 from hearth.members where circle_id = c.id and profile_id = p_uid) then perform hearth.fail('not_found'); end if;
  if c.status = 'open' then
    delete from hearth.members where circle_id = c.id and profile_id = p_uid;
  elsif c.status = 'drawn' then
    perform hearth.mend_out(c.id, p_uid);
  else
    perform hearth.fail('circle_drawn');                                  -- after the reveal there's nothing to leave
  end if;
  return jsonb_build_object('left', true);
end;
$$;

create or replace function public.api_remove_member(p_uid uuid, p_circle uuid, p_member uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles := hearth.organized(p_uid, p_circle);
begin
  if p_member = p_uid then perform hearth.fail('organizer_cannot_leave'); end if;
  select * into c from hearth.circles where id = c.id for update;
  if not exists (select 1 from hearth.members where circle_id = c.id and profile_id = p_member) then perform hearth.fail('not_found'); end if;
  if c.status = 'open' then
    delete from hearth.members where circle_id = c.id and profile_id = p_member;
  elsif c.status = 'drawn' then
    perform hearth.mend_out(c.id, p_member);
  else
    perform hearth.fail('circle_drawn');
  end if;
  return jsonb_build_object('removed', true);
end;
$$;

-- ───────── joining: before the draw, or late (slotted in) ─────────

create or replace function public.api_join_circle(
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
  late boolean := false;
begin
  if not hearth.hit('join:' || p_uid, 30, 3600) then raise exception 'slow_down'; end if;
  -- one join at a time per circle, and never in the middle of a draw
  select * into c from hearth.circles where invite_code = lower(btrim(p_code)) for update;
  if not found or c.status = 'closed' then perform hearth.fail('invite_not_found'); end if;
  existing := exists (select 1 from hearth.members where circle_id = c.id and profile_id = p_uid);
  if not existing then
    if hearth.flag_on('signups_paused') then perform hearth.fail('paused'); end if;
    if c.status = 'drawn' and c.exchange_at > now() then late := true;
    elsif c.status <> 'open' then perform hearth.fail('circle_drawn'); end if;
    if (select count(*) from hearth.members where circle_id = c.id) >= 2000 then perform hearth.fail('circle_full'); end if;
  end if;
  if nm is null then perform hearth.fail('name_required'); end if;
  -- two Riyas in one circle: their Santas couldn't tell them apart
  if exists (select 1 from hearth.members where circle_id = c.id and profile_id <> p_uid and lower(display_name) = lower(nm)) then
    perform hearth.fail('name_taken');
  end if;
  if cardinality(p_likes) > 3 or cardinality(p_dislikes) > 3 then perform hearth.fail('too_many_chips'); end if;
  if exists (select 1 from unnest(coalesce(p_likes, '{}') || coalesce(p_dislikes, '{}')) x
             where x is null or char_length(btrim(x)) not between 1 and 24) then perform hearth.fail('bad_chip'); end if;

  if existing then
    -- saving your answers again (also after the draw: your Santa sees the newest wish)
    update hearth.members as mm set
      display_name = nm, wish = w,
      wish_status = case when mm.wish is distinct from w then p_wish_status::hearth.text_status else mm.wish_status end,
      likes = coalesce(p_likes, '{}'), dislikes = coalesce(p_dislikes, '{}'), wishlist_url = nullif(btrim(p_wishlist), ''),
      linkedin = nullif(btrim(p_linkedin), ''), x_handle = nullif(btrim(p_x), ''), instagram = nullif(btrim(p_instagram), ''),
      reveal_ok = p_reveal_ok
    where circle_id = c.id and profile_id = p_uid
    returning * into m;
  else
    if late then perform set_config('hearth.mending', 'on', true); end if;
    insert into hearth.members (circle_id, profile_id, display_name, wish, wish_status, likes, dislikes,
                                wishlist_url, linkedin, x_handle, instagram, reveal_ok)
    values (c.id, p_uid, nm, w, p_wish_status::hearth.text_status, coalesce(p_likes, '{}'), coalesce(p_dislikes, '{}'),
            nullif(btrim(p_wishlist), ''), nullif(btrim(p_linkedin), ''), nullif(btrim(p_x), ''), nullif(btrim(p_instagram), ''), p_reveal_ok)
    returning * into m;
    if late then
      perform hearth.mend_in(c.id, p_uid);
      perform set_config('hearth.mending', 'off', true);
    end if;
  end if;

  if me.name is null then update hearth.profiles set name = nm where id = p_uid; end if;
  select * into c from hearth.circles where id = c.id;
  return jsonb_build_object('circle', hearth.circle_card(c), 'me', hearth.member_json(m), 'joined', not existing, 'late', late);
end;
$$;

-- ───────── health: show each flag's setting (the season's end is a date, not on/off) ─────────

create or replace function public.api_health() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'ok', true,
    'at', now(),
    'flags', coalesce((select jsonb_object_agg(key, case when value is not null and value <> 'null'::jsonb then value else to_jsonb(enabled) end)
                       from hearth.flags), '{}'::jsonb)
  );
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
