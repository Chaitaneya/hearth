-- Hearth · 0009 · a shorter wait: the exchange can be 40 hours away (it was 60)
--   • names are drawn at least a day before the exchange (it was 2 days), so there's still a day to buy a gift.
--   • the usual draw stays 3 days before the exchange. If that's less than 12 hours from now, it's 2 days before,
--     but never sooner than 16 hours from now, so people have time to join.
--   • the shortest circle: start it now, names are drawn in 16 hours, and the exchange is a day after that.
-- No new short codes.

-- The table's own rule: at least a day between the draw and the exchange (it was 2 days).
-- 0001 left that check unnamed, so it's found by what it says.
do $$
declare r record;
begin
  for r in select conname from pg_constraint
           where conrelid = 'hearth.circles'::regclass and contype = 'c'
             and pg_get_constraintdef(oid) like '%draw_at <= (exchange_at - %'
  loop
    execute format('alter table hearth.circles drop constraint %I', r.conname);
  end loop;
end $$;
alter table hearth.circles add constraint circles_draw_before_exchange check (draw_at <= exchange_at - interval '1 day');

/**
 * Check the dates and money of a circle; returns the draw time to use.
 * Default draw: 3 days before the exchange. If that's less than 12 hours from now, 2 days before, but never sooner
 * than 16 hours from now. Names are drawn at least an hour from now and at least a day before the exchange, so
 * there's time to join and time to buy a gift.
 * On edits (p_old_*), unchanged dates are kept as they are, so renaming a circle the day before the draw works.
 */
create or replace function hearth.check_circle(p_exchange_at timestamptz, p_timezone text, p_draw_at timestamptz,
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
    if p_exchange_at < now() + interval '40 hours' then perform hearth.fail('exchange_too_soon'); end if;
    if p_exchange_at > season_end then perform hearth.fail('exchange_too_late'); end if;
    draw := coalesce(p_draw_at, case when p_exchange_at - interval '3 days' >= now() + interval '12 hours'
                                     then p_exchange_at - interval '3 days'
                                     else greatest(p_exchange_at - interval '2 days', now() + interval '16 hours') end);
    if draw > p_exchange_at - interval '1 day' then perform hearth.fail('draw_too_late'); end if;
    if draw < now() + interval '1 hour' then perform hearth.fail('draw_too_soon'); end if;
  end if;
  if (p_budget_amount is null) <> (p_budget_currency is null) then perform hearth.fail('bad_budget'); end if;
  if p_budget_amount is not null and (p_budget_amount < 0 or p_budget_amount > 10000000) then perform hearth.fail('bad_budget'); end if;
  if p_reveal not in ('everyone', 'both_agree') then perform hearth.fail('bad_reveal'); end if;
  return draw;
end;
$$;
