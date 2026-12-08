-- Hearth · 0007 · the reveal
--   • at the exchange time the timer (every 5 minutes) reveals the circle; the organizer can also "Reveal now"
--     (say the team swapped gifts early).
--   • after the reveal each person sees who their own Santa was, and only that. Nobody ever sees the whole list.
--       everyone   → you see your Santa
--       both_agree → you see your Santa only if you both said yes. Otherwise "stays a mystery", never who said no.
--   • 2–3 gifts each: one Santa per loop, each shown (or kept a mystery) on its own.
--   • once the exchange time has passed nobody leaves or is removed (no new giftees after the gifts are swapped).
-- New short codes: not_drawn, already_revealed, exchange_over.

alter table hearth.circles add column revealed_at timestamptz;
create index circles_reveal_due_idx on hearth.circles (exchange_at) where status = 'drawn';

-- The circle card says when the Santas were revealed.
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
    'revealed_at', c.revealed_at,
    'timezone', c.timezone,
    'budget_amount', c.budget_amount,
    'budget_currency', c.budget_currency,
    'reveal', c.reveal_style,
    'status', c.status
  );
$$;

/** Who was Santa for this person, loop by loop: a name, or hidden. Only meaningful once the circle is revealed. */
create function hearth.santas_json(c hearth.circles, p_uid uuid) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(
           case when c.reveal_style = 'everyone' or (me.reveal_ok is true and s.reveal_ok is true)
                then jsonb_build_object('loop', a.loop, 'name', s.display_name)
                else jsonb_build_object('loop', a.loop, 'hidden', true) end
           order by a.loop), '[]'::jsonb)
  from hearth.assignments a
  join hearth.members s  on s.circle_id = a.circle_id and s.profile_id = a.santa_id
  join hearth.members me on me.circle_id = a.circle_id and me.profile_id = a.giftee_id
  where a.circle_id = c.id and a.giftee_id = p_uid;
$$;

-- Missions now carry the reveal: `santas` (only once revealed: before that the word isn't even there) and
-- `chose_mystery` (you said no to the reveal).
create or replace function public.api_my_missions(p_uid uuid) returns jsonb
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
        where a.circle_id = c.id and a.santa_id = p_uid), '[]'::jsonb),
      'chose_mystery', c.reveal_style = 'both_agree' and m.reveal_ok is not true
    ) || case when c.status = 'revealed' then jsonb_build_object('santas', hearth.santas_json(c, p_uid)) else '{}'::jsonb end
    order by c.exchange_at)
    from hearth.circles c
    join hearth.members m on m.circle_id = c.id and m.profile_id = p_uid
    where c.status in ('drawn', 'revealed')), '[]'::jsonb);
end;
$$;

/** The timer: reveal every drawn circle whose exchange time has come. */
create function public.api_reveal_due() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  n int;
begin
  -- a circle busy with a late join or a leave is skipped and revealed on the next run
  with due as (
    select id from hearth.circles
    where status = 'drawn' and exchange_at <= now()
    order by exchange_at limit 500 for update skip locked
  ), done as (
    update hearth.circles x set status = 'revealed', revealed_at = now()
    from due where x.id = due.id
    returning 1
  )
  select count(*) into n from done;
  return jsonb_build_object('revealed', n);
end;
$$;

/** The organizer reveals early (gifts swapped before the planned time). */
create function public.api_reveal_now(p_uid uuid, p_circle uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  c hearth.circles := hearth.organized(p_uid, p_circle);
begin
  select * into c from hearth.circles where id = c.id for update;
  if c.status = 'open' then perform hearth.fail('not_drawn'); end if;
  if c.status <> 'drawn' then perform hearth.fail('already_revealed'); end if;
  update hearth.circles set status = 'revealed', revealed_at = now() where id = c.id returning * into c;
  return hearth.circle_card(c);
end;
$$;

-- ───────── after the exchange: nobody leaves or is removed ─────────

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
  elsif c.status = 'drawn' and c.exchange_at > now() then
    perform hearth.mend_out(c.id, p_uid);
  else
    perform hearth.fail('exchange_over');                                 -- gifts are swapped: nothing to leave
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
  elsif c.status = 'drawn' and c.exchange_at > now() then
    perform hearth.mend_out(c.id, p_member);
  else
    perform hearth.fail('exchange_over');
  end if;
  return jsonb_build_object('removed', true);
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
