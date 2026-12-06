-- Hearth · 0004 · safety around the draw (found by edge-case testing).
--   • joining, leaving or changing settings at the very moment names are drawn can't sneak past the draw
--     (someone with no mission, or a broken loop): members and settings changes wait for a draw in progress,
--     then see that it happened
--   • the 5-minute timer can't get stuck behind circles that are still waiting for people
--   • two people in one circle can't have the same name (their Santas couldn't tell them apart)
-- New short code: name_taken.

-- ───────── members can only come and go while the circle is open ─────────

create function hearth.members_guard() returns trigger
language plpgsql set search_path = '' as $$
declare
  st hearth.circle_status;
begin
  -- wait for a draw in progress on this circle (and make a draw wait for us)
  select status into st from hearth.circles where id = coalesce(new.circle_id, old.circle_id) for share;
  if not found or st = 'open' then return coalesce(new, old); end if;   -- open, or the whole circle is being deleted
  if tg_op = 'INSERT' then perform hearth.fail('circle_drawn'); end if;
  -- after the draw, people only go when their whole account is deleted (their loops get repaired later)
  if not exists (select 1 from hearth.profiles where id = old.profile_id) then return old; end if;
  perform hearth.fail('circle_drawn');
  return null;
end;
$$;
create trigger members_guard before insert or delete on hearth.members
  for each row execute function hearth.members_guard();

/** Settings lock at the draw, even if a change was already on its way when the names were drawn. */
create function hearth.circles_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if old.status <> 'open' and (new.name, new.gifts_per_person, new.exchange_at, new.timezone, new.draw_at,
                               new.budget_amount, new.budget_currency, new.reveal_style)
                     is distinct from (old.name, old.gifts_per_person, old.exchange_at, old.timezone, old.draw_at,
                                       old.budget_amount, old.budget_currency, old.reveal_style) then
    perform hearth.fail('circle_drawn');
  end if;
  return new;
end;
$$;
create trigger circles_guard before update on hearth.circles
  for each row execute function hearth.circles_guard();

-- ───────── the timer: circles still waiting for people never block the ones that can draw ─────────

create or replace function public.api_draw_due() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles;
  drawn int := 0;
  waiting int;
begin
  -- not enough people yet: say so (once) and leave them out; they draw as soon as enough join
  with short as (
    select x.id from hearth.circles x
    where x.status = 'open' and x.draw_at <= now()
      and (select count(*) from hearth.members m where m.circle_id = x.id) < 2 * x.gifts_per_person + 1
  )
  update hearth.circles set draw_waiting = 'not_enough_people'
  where id in (select id from short) and draw_waiting is distinct from 'not_enough_people';
  select count(*) into waiting from hearth.circles x
  where x.status = 'open' and x.draw_at <= now()
    and (select count(*) from hearth.members m where m.circle_id = x.id) < 2 * x.gifts_per_person + 1;

  for c in select * from hearth.circles x
           where x.status = 'open' and x.draw_at <= now()
             and (select count(*) from hearth.members m where m.circle_id = x.id) >= 2 * x.gifts_per_person + 1
           order by x.draw_at limit 25 for update skip locked loop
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

-- ───────── joining: no two people with the same name in a circle ─────────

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
  -- two Riyas in one circle: their Santas couldn't tell them apart
  if exists (select 1 from hearth.members where circle_id = c.id and profile_id <> p_uid and lower(display_name) = lower(nm)) then
    perform hearth.fail('name_taken');
  end if;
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
