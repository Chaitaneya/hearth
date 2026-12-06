-- Hearth · 0003 · the draw (who gives to whom) and missions.
-- Rules (plan/02-draw-rules.md):
--   • everyone gives exactly `gifts` gifts and gets exactly `gifts` (1–3), as that many loops laid on top of each other
--   • nobody is their own Santa, nobody gets the same person twice, nobody is Santa AND giftee of the same person
--   • at least 2 × gifts + 1 people (with fewer, the rules can't all hold)
--   • it runs here, in one transaction, so it can't half-finish; the result is checked again before it's kept
--   • nobody can see the list: not the organizer, not the website. Each person sees only their own giftee(s).
-- New short codes: not_enough_people, already_drawn, mission_opened, draw_failed.

alter table hearth.circles add column draw_waiting text;   -- why an automatic draw is waiting (e.g. not_enough_people)

-- The circle card now says when names were actually drawn (the organizer can draw early).
create or replace function hearth.circle_card(c hearth.circles) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'id', c.id,
    'name', c.name,
    'organizer', (select name from hearth.profiles where id = c.organizer_id),
    'members', (select count(*) from hearth.members m where m.circle_id = c.id),
    'gifts', c.gifts_per_person,
    'exchange_at', c.exchange_at,
    'draw_at', c.draw_at,
    'drawn_at', c.drawn_at,
    'timezone', c.timezone,
    'budget_amount', c.budget_amount,
    'budget_currency', c.budget_currency,
    'reveal', c.reveal_style,
    'status', c.status
  );
$$;

-- ───────── the loops ─────────

/**
 * For n people (numbered 1..n) and g loops, returns giftee numbers: element (k-1)*n + i is who person i gives to in
 * loop k. Each loop is one shuffled ring; rule-breaking links are repaired by swapping the giftee with a random
 * other place in the ring, and if a ring gets stuck the whole draw starts again (tiny circles only).
 */
create function hearth.draw_rings(n int, g int) returns int[]
language plpgsql volatile set search_path = '' as $$
declare
  nxt int[];
  ord int[];
  attempt int; k int; i int; j int; a int; b int; t int; bad int; tries int;
  stuck boolean;
begin
  if n < 2 * g + 1 then perform hearth.fail('not_enough_people'); end if;
  for attempt in 1..200 loop
    nxt := array_fill(0, array[g * n]);
    stuck := false;
    k := 1;
    while k <= g and not stuck loop
      select array_agg(x order by random()) into ord from generate_series(1, n) x;
      tries := 0;
      loop
        bad := 0;
        for i in 1..n loop
          a := ord[i];
          b := ord[i % n + 1];
          -- a → b breaks a rule if an earlier loop already has a → b (same person twice) or b → a (a swap)
          if (k > 1 and (nxt[a] = b or nxt[b] = a)) or (k > 2 and (nxt[n + a] = b or nxt[n + b] = a)) then
            bad := i;
            exit;
          end if;
        end loop;
        exit when bad = 0;
        tries := tries + 1;
        if tries > 4 * n + 60 then stuck := true; exit; end if;
        j := 1 + floor(random() * n)::int;
        t := ord[bad % n + 1]; ord[bad % n + 1] := ord[j]; ord[j] := t;
      end loop;
      if not stuck then
        for i in 1..n loop nxt[(k - 1) * n + ord[i]] := ord[i % n + 1]; end loop;
        k := k + 1;
      end if;
    end loop;
    if not stuck then return nxt; end if;
  end loop;
  perform hearth.fail('draw_failed');
end;
$$;

/** Checks a circle's saved draw against every rule. Raises draw_failed if anything is off (rolls the draw back). */
create function hearth.check_draw(p_circle uuid) returns void
language plpgsql stable set search_path = '' as $$
declare
  g int := (select gifts_per_person from hearth.circles where id = p_circle);
  n int := (select count(*) from hearth.members where circle_id = p_circle);
begin
  if (select count(*) from hearth.assignments where circle_id = p_circle) <> n * g
     -- every member gives once and gets once in every loop
     or exists (select 1 from hearth.members m cross join generate_series(1, g) l
                where m.circle_id = p_circle
                  and ((select count(*) from hearth.assignments a where a.circle_id = p_circle and a.loop = l and a.santa_id = m.profile_id) <> 1
                    or (select count(*) from hearth.assignments a where a.circle_id = p_circle and a.loop = l and a.giftee_id = m.profile_id) <> 1))
     -- nobody gets the same person twice
     or exists (select 1 from hearth.assignments a where a.circle_id = p_circle
                group by a.santa_id, a.giftee_id having count(*) > 1)
     -- nobody is Santa and giftee of the same person
     or exists (select 1 from hearth.assignments a join hearth.assignments b
                  on b.circle_id = a.circle_id and b.santa_id = a.giftee_id and b.giftee_id = a.santa_id
                where a.circle_id = p_circle)
     or exists (select 1 from hearth.assignments a where a.circle_id = p_circle and a.santa_id = a.giftee_id)
  then
    perform hearth.fail('draw_failed');
  end if;
end;
$$;

/** Draw names for one circle (row must already be locked). Replaces any earlier draw. */
create function hearth.draw_circle(c hearth.circles) returns void
language plpgsql volatile set search_path = '' as $$
declare
  ids uuid[];
  n int;
  nxt int[];
begin
  select array_agg(profile_id order by joined_at, profile_id) into ids from hearth.members where circle_id = c.id;
  n := coalesce(cardinality(ids), 0);
  nxt := hearth.draw_rings(n, c.gifts_per_person);
  delete from hearth.assignments where circle_id = c.id;
  insert into hearth.assignments (circle_id, loop, santa_id, giftee_id)
  select c.id, k, ids[i], ids[nxt[(k - 1) * n + i]]
  from generate_series(1, c.gifts_per_person) k, generate_series(1, n) i;
  perform hearth.check_draw(c.id);
  update hearth.circles set status = 'drawn', drawn_at = now(), draw_waiting = null where id = c.id;
end;
$$;

-- ───────── drawing: automatic (on draw day) and by the organizer ─────────

/** Called every few minutes by the Worker's timer: draws every open circle whose draw time has come. */
create function public.api_draw_due() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles;
  drawn int := 0;
  waiting int := 0;
begin
  for c in select * from hearth.circles where status = 'open' and draw_at <= now()
           order by draw_at limit 25 for update skip locked loop
    if (select count(*) from hearth.members where circle_id = c.id) < 2 * c.gifts_per_person + 1 then
      -- not enough people yet: wait (the organizer sees why); it draws as soon as enough join
      update hearth.circles set draw_waiting = 'not_enough_people' where id = c.id and draw_waiting is distinct from 'not_enough_people';
      waiting := waiting + 1;
      continue;
    end if;
    begin
      perform hearth.draw_circle(c);
      drawn := drawn + 1;
    exception when others then
      update hearth.circles set draw_waiting = 'draw_failed' where id = c.id;
      waiting := waiting + 1;
    end;
  end loop;
  return jsonb_build_object('drawn', drawn, 'waiting', waiting);
end;
$$;

/**
 * The organizer lights the fire early, or draws again. Drawing again is only allowed while nobody has opened
 * their mission (after that, someone may already be shopping).
 */
create function public.api_draw_now(p_uid uuid, p_circle uuid, p_redraw boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles := hearth.organized(p_uid, p_circle);
begin
  select * into c from hearth.circles where id = c.id for update;
  if c.status = 'open' then
    null;
  elsif c.status = 'drawn' and p_redraw then
    if exists (select 1 from hearth.assignments where circle_id = c.id and opened_at is not null) then
      perform hearth.fail('mission_opened');
    end if;
  else
    perform hearth.fail('already_drawn');
  end if;
  if not hearth.hit('draw:' || p_uid, 10, 3600) then raise exception 'slow_down'; end if;
  perform hearth.draw_circle(c);
  select * into c from hearth.circles where id = c.id;
  return hearth.circle_card(c);
end;
$$;

-- ───────── missions: each person sees only their own giftee(s) ─────────

/** What a Santa sees about their giftee. Wishes show once they've passed the checks. */
create function hearth.giftee_json(m hearth.members) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'name', m.display_name,
    'wish', case when m.wish_status = 'ok' then m.wish end,
    'wish_waiting', m.wish is not null and m.wish_status in ('pending', 'held'),
    'likes', to_jsonb(m.likes), 'dislikes', to_jsonb(m.dislikes),
    'wishlist_url', m.wishlist_url, 'linkedin', m.linkedin, 'x', m.x_handle, 'instagram', m.instagram
  );
$$;

create function public.api_my_missions(p_uid uuid) returns jsonb
language plpgsql security definer stable set search_path = '' as $$
begin
  perform hearth.me(p_uid);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'circle', hearth.circle_card(c),
      'missions', coalesce((
        select jsonb_agg(jsonb_build_object('loop', a.loop, 'opened', a.opened_at is not null, 'giftee', hearth.giftee_json(g))
                         order by a.loop)
        from hearth.assignments a
        join hearth.members g on g.circle_id = a.circle_id and g.profile_id = a.giftee_id
        where a.circle_id = c.id and a.santa_id = p_uid), '[]'::jsonb)
    ) order by c.exchange_at)
    from hearth.circles c
    join hearth.members m on m.circle_id = c.id and m.profile_id = p_uid
    where c.status in ('drawn', 'revealed')), '[]'::jsonb);
end;
$$;

/** You opened your mission (Mac or website). Once anyone has, the organizer can't draw again. */
create function public.api_open_mission(p_uid uuid, p_circle uuid, p_loop int) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform hearth.me(p_uid);
  update hearth.assignments set opened_at = coalesce(opened_at, now())
  where circle_id = p_circle and santa_id = p_uid and loop = p_loop;
  if not found then perform hearth.fail('not_found'); end if;
  return jsonb_build_object('opened', true);
end;
$$;

-- ───────── my circle: now also says how the draw is going ─────────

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
      -- after the draw: how many have opened their mission (a count, never who has whom)
      'opened', (select count(distinct santa_id) from hearth.assignments where circle_id = c.id and opened_at is not null),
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
