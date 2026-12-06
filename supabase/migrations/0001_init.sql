-- Hearth · 0001 · tables and locks
--
-- How access works:
--   * Every table lives in the private schema `hearth`. Nothing in it is granted to `anon` or
--     `authenticated`, and row-level security is on with no policies, so the public API keys can't
--     read or write a single row even if someone finds them.
--   * The only door is the Cloudflare Worker. It holds the secret key (service_role) and calls the
--     `public.api_*` functions below. Those functions are the only things service_role may execute.
--   * Supabase Auth (Google sign-in, email codes) owns `auth.users`; a profile row hangs off it and is
--     deleted with it.

create schema if not exists hearth;
revoke all on schema hearth from public;

-- ───────────────────────────── types ─────────────────────────────

-- Every piece of text people write goes through a check before anyone else sees it.
create type hearth.text_status as enum ('pending', 'ok', 'held', 'hidden');
create type hearth.circle_status as enum ('open', 'drawn', 'revealed', 'closed');
create type hearth.reveal_style as enum ('everyone', 'both_agree');
create type hearth.report_kind as enum ('note', 'member_wish', 'bigfire_wish');

-- ───────────────────────────── helpers ─────────────────────────────

-- Trim, squash runs of whitespace, drop control characters. Empty → null. Too long → error.
create function hearth.clean(p text, max_len int)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  t text;
begin
  if p is null then return null; end if;
  t := regexp_replace(p, '[\x00-\x08\x0B-\x1F\x7F]', '', 'g');
  t := btrim(regexp_replace(t, '\s+', ' ', 'g'));
  if t = '' then return null; end if;
  if char_length(t) > max_len then
    raise exception 'too_long' using errcode = '22001', detail = max_len::text;
  end if;
  return t;
end;
$$;

-- ───────────────────────────── people ─────────────────────────────

create table hearth.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  email       text not null,                       -- private: never shown to anyone
  name        text check (char_length(name) between 1 and 40),
  blocked     boolean not null default false,
  created_at  timestamptz not null default now(),
  seen_at     timestamptz not null default now()
);

-- ───────────────────────────── circles ─────────────────────────────

create table hearth.circles (
  id                uuid primary key default gen_random_uuid(),
  name              text not null check (char_length(name) between 1 and 60),
  organizer_id      uuid references hearth.profiles (id) on delete set null,
  -- Shown again to the organizer on /manage; "new link" rotates it. Joining also needs sign-in.
  invite_code       text not null unique check (invite_code ~ '^[a-z]{3,10}-[a-z]{3,10}-[0-9]{4}$'),
  gifts_per_person  smallint not null default 1 check (gifts_per_person between 1 and 3),
  exchange_at       timestamptz not null,
  timezone          text not null check (char_length(timezone) between 1 and 64),  -- IANA name, checked on write
  draw_at           timestamptz not null,
  budget_amount     integer check (budget_amount between 0 and 10000000),
  budget_currency   char(3) check (budget_currency ~ '^[A-Z]{3}$'),
  reveal_style      hearth.reveal_style not null default 'everyone',
  status            hearth.circle_status not null default 'open',
  drawn_at          timestamptz,
  created_at        timestamptz not null default now(),
  check (draw_at <= exchange_at - interval '2 days'),
  check ((budget_amount is null) = (budget_currency is null))
);
create index circles_organizer_idx on hearth.circles (organizer_id);
create index circles_draw_due_idx on hearth.circles (draw_at) where status = 'open';

create table hearth.members (
  circle_id     uuid not null references hearth.circles (id) on delete cascade,
  profile_id    uuid not null references hearth.profiles (id) on delete cascade,
  display_name  text not null check (char_length(display_name) between 1 and 40),
  wish          text check (char_length(wish) <= 280),
  wish_status   hearth.text_status not null default 'pending',
  likes         text[] not null default '{}' check (cardinality(likes) <= 3),
  dislikes      text[] not null default '{}' check (cardinality(dislikes) <= 3),
  wishlist_url  text check (char_length(wishlist_url) <= 500 and wishlist_url ~ '^https://'),  -- shop list checked by the Worker
  linkedin      text check (linkedin ~ '^[A-Za-z0-9-]{3,100}$'),     -- linkedin.com/in/<this>
  x_handle      text check (x_handle ~ '^[A-Za-z0-9_]{1,15}$'),
  instagram     text check (instagram ~ '^[A-Za-z0-9._]{1,30}$'),
  reveal_ok     boolean,                                              -- only asked when reveal_style = both_agree
  joined_at     timestamptz not null default now(),
  primary key (circle_id, profile_id)
);
create index members_profile_idx on hearth.members (profile_id);

-- Who gives to whom. One row per (circle, loop, santa). Loops 1..gifts_per_person.
-- Never returned as a list by any function: each person only ever gets their own rows.
create table hearth.assignments (
  circle_id      uuid not null,
  loop           smallint not null check (loop between 1 and 3),
  santa_id       uuid not null,
  giftee_id      uuid not null,
  opened_at      timestamptz,             -- mission gift opened (Mac or /mission); late joiners avoid these
  gift_ready_at  timestamptz,
  muted          boolean not null default false,   -- giftee muted this Santa's notes
  created_at     timestamptz not null default now(),
  primary key (circle_id, loop, santa_id),
  unique (circle_id, loop, giftee_id),
  check (santa_id <> giftee_id),
  foreign key (circle_id, santa_id) references hearth.members (circle_id, profile_id) on delete cascade,
  foreign key (circle_id, giftee_id) references hearth.members (circle_id, profile_id) on delete cascade
);
create index assignments_giftee_idx on hearth.assignments (giftee_id);
create index assignments_santa_idx on hearth.assignments (santa_id);

-- Santa → giftee, one way, one a day per giftee, delivered the next morning.
create table hearth.notes (
  id          uuid primary key default gen_random_uuid(),
  circle_id   uuid not null,
  santa_id    uuid not null,
  giftee_id   uuid not null,
  body        text not null check (char_length(body) between 1 and 200),
  status      hearth.text_status not null default 'pending',
  sent_on     date not null default ((now() at time zone 'utc')::date),
  deliver_at  timestamptz not null,
  created_at  timestamptz not null default now(),
  unique (circle_id, santa_id, giftee_id, sent_on),
  foreign key (circle_id, santa_id) references hearth.members (circle_id, profile_id) on delete cascade,
  foreign key (circle_id, giftee_id) references hearth.members (circle_id, profile_id) on delete cascade
);
create index notes_giftee_idx on hearth.notes (giftee_id, deliver_at);

-- ───────────────────────────── the Big Fire ─────────────────────────────

-- Strangers: first name + place + wish (+ short note). No handles, links or contact details, ever.
create table hearth.bigfire_wishes (
  id            uuid primary key default gen_random_uuid(),
  profile_id    uuid not null unique references hearth.profiles (id) on delete cascade,  -- one wish per person
  first_name    text not null check (char_length(first_name) between 1 and 20),
  place         text not null check (char_length(place) between 1 and 40),
  birth_year    smallint not null check (birth_year between 1900 and 2100),  -- 16+ checked on write
  wish          text not null check (char_length(wish) between 1 and 280),
  note          text check (char_length(note) <= 200),
  status        hearth.text_status not null default 'pending',
  consent_at    timestamptz not null,
  batched_at    timestamptz,             -- last time it went into a static batch file
  landed_count  integer not null default 0,
  created_at    timestamptz not null default now()
);
create index bigfire_ok_idx on hearth.bigfire_wishes (batched_at nulls first) where status = 'ok';
create index bigfire_pending_idx on hearth.bigfire_wishes (created_at) where status = 'pending';

-- ───────────────────────────── Macs ─────────────────────────────

-- "Connect my Mac": the website makes a one-time code (10 min), the app swaps it for a device token.
create table hearth.connect_codes (
  code_hash   bytea primary key,
  profile_id  uuid not null references hearth.profiles (id) on delete cascade,
  expires_at  timestamptz not null,
  used_at     timestamptz
);

create table hearth.devices (
  id            uuid primary key default gen_random_uuid(),
  profile_id    uuid not null references hearth.profiles (id) on delete cascade,
  token_hash    bytea not null unique,   -- sha256 of a 32-byte random token; the token lives in the Mac's Keychain
  label         text check (char_length(label) <= 60),
  created_at    timestamptz not null default now(),
  last_seen_at  timestamptz,
  revoked_at    timestamptz
);
create index devices_profile_idx on hearth.devices (profile_id);

-- ───────────────────────────── safety ─────────────────────────────

create table hearth.reports (
  id           uuid primary key default gen_random_uuid(),
  reporter_id  uuid references hearth.profiles (id) on delete set null,
  kind         hearth.report_kind not null,
  target_id    text not null check (char_length(target_id) <= 100),
  reason       text check (char_length(reason) <= 200),
  created_at   timestamptz not null default now(),
  resolved_at  timestamptz,
  unique (reporter_id, kind, target_id)
);
create index reports_open_idx on hearth.reports (created_at) where resolved_at is null;

-- Kill switches and small settings, flipped from the Supabase table editor.
create table hearth.flags (
  key         text primary key,
  enabled     boolean not null default false,
  value       jsonb,
  note        text,
  updated_at  timestamptz not null default now()
);
insert into hearth.flags (key, enabled, value, note) values
  ('signups_paused', false, null, 'Stop new accounts and joins'),
  ('bigfire_paused', false, null, 'Stop new Big Fire wishes and hide the Big Fire'),
  ('notes_paused',   false, null, 'Stop new notes'),
  ('fire_full',      false, null, 'Waitlist page instead of sign-up (free-tier ceiling)'),
  ('season_ends',    true,  '"2027-01-15T00:00:00Z"', 'Everything is deleted at this moment');

-- Fixed-window counters for rate limits: key like 'join:<profile>' or 'code:<ip>'.
create table hearth.rate_counters (
  key           text not null,
  window_start  timestamptz not null,
  hits          integer not null default 0,
  primary key (key, window_start)
);

-- Returns true if the action is allowed (and counts it), false once `max_hits` is reached in the window.
create function hearth.hit(p_key text, p_max int, p_window_seconds int)
returns boolean
language plpgsql
set search_path = ''
as $$
declare
  w timestamptz := to_timestamp(floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
  n int;
begin
  insert into hearth.rate_counters as rc (key, window_start, hits)
  values (p_key, w, 1)
  on conflict (key, window_start) do update set hits = rc.hits + 1
  returning hits into n;
  return n <= p_max;
end;
$$;

-- ───────────────────────────── lock everything ─────────────────────────────

do $$
declare
  t record;
begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'hearth' and c.relkind = 'r'
  loop
    execute format('alter table hearth.%I enable row level security', t.relname);
    execute format('revoke all on hearth.%I from public, anon, authenticated', t.relname);
  end loop;
end;
$$;
revoke all on all functions in schema hearth from public, anon, authenticated;
alter default privileges in schema hearth revoke all on tables from public, anon, authenticated;
alter default privileges in schema hearth revoke all on functions from public, anon, authenticated;

-- ───────────────────────────── API (called only by the Worker) ─────────────────────────────

-- Keep-alive + status for the Worker and the 6-hourly GitHub Action.
create function public.api_health()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'ok', true,
    'at', now(),
    'flags', coalesce((select jsonb_object_agg(key, enabled) from hearth.flags), '{}'::jsonb)
  );
$$;

-- Called on every signed-in page load. Creates the profile on first sign-in.
-- p_uid / p_email come from the verified sign-in token, never from the browser.
create function public.api_me(p_uid uuid, p_email text, p_name text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  prof hearth.profiles;
  nm text;
begin
  begin
    nm := hearth.clean(p_name, 40);
  exception when string_data_right_truncation then
    nm := left(hearth.clean(left(p_name, 200), 200), 40);   -- Google names can be long; just cut them
  end;

  insert into hearth.profiles as p (id, email, name)
  values (p_uid, lower(p_email), nm)
  on conflict (id) do update
    set email   = excluded.email,
        name    = coalesce(p.name, excluded.name),
        seen_at = now()
  returning * into prof;

  return jsonb_build_object(
    'id', prof.id,
    'name', prof.name,
    'email', prof.email,
    'blocked', prof.blocked,
    'circles', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', c.id,
               'name', c.name,
               'organizer', c.organizer_id = prof.id,
               'status', c.status,
               'gifts', c.gifts_per_person,
               'draw_at', c.draw_at,
               'exchange_at', c.exchange_at,
               'timezone', c.timezone
             ) order by c.exchange_at)
      from hearth.members m join hearth.circles c on c.id = m.circle_id
      where m.profile_id = prof.id
    ), '[]'::jsonb),
    'bigfire', exists (select 1 from hearth.bigfire_wishes b where b.profile_id = prof.id)
  );
end;
$$;

create function public.api_set_name(p_uid uuid, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  nm text := hearth.clean(p_name, 40);
begin
  if nm is null then
    raise exception 'name_required' using errcode = '22023';
  end if;
  update hearth.profiles set name = nm where id = p_uid;
  if not found then
    raise exception 'no_profile' using errcode = '22023';
  end if;
  return jsonb_build_object('name', nm);
end;
$$;

-- Only the Worker (service_role) may call api_* functions. Supabase grants new functions in `public`
-- to anon/authenticated by default, so take that away explicitly, for these and for future ones.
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
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
