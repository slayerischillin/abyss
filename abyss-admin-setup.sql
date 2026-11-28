-- Abyss: admin panel (F2 for @slayer). Paste all of this into Supabase > SQL Editor > New query, then press Run.
-- Safe to run more than once. Needs abyss-session-names-setup.sql (admins list) and abyss-profiles-setup.sql first.

-- make sure @slayer is an admin
create table if not exists public.abyss_admins (user_id uuid primary key references auth.users(id) on delete cascade);
alter table public.abyss_admins enable row level security;
revoke all on public.abyss_admins from anon, authenticated;
insert into public.abyss_admins (user_id) select id from public.profiles where lower(username) = 'slayer' on conflict do nothing;
create or replace function public.is_abyss_admin() returns boolean
language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.abyss_admins where user_id = auth.uid())
$$;
grant execute on function public.is_abyss_admin() to authenticated;

-- 1) announcements: a banner every user sees when they open Abyss
create table if not exists public.announcements (
  id         bigint generated always as identity primary key,
  text       text not null check (length(text) between 1 and 400),
  kind       text not null default 'info' check (kind in ('info','warn','party')),
  active     boolean not null default true,
  expires_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.announcements enable row level security;
drop policy if exists "everyone reads announcements" on public.announcements;
drop policy if exists "admins write announcements" on public.announcements;
create policy "everyone reads announcements" on public.announcements for select using (true);
create policy "admins write announcements" on public.announcements for all to authenticated using (public.is_abyss_admin()) with check (public.is_abyss_admin());
grant select on public.announcements to anon, authenticated;
grant insert, update, delete on public.announcements to authenticated;

-- 2) app switches (maintenance mode and its message)
create table if not exists public.app_flags (key text primary key, value jsonb not null default '{}'::jsonb, updated_at timestamptz not null default now());
alter table public.app_flags enable row level security;
drop policy if exists "everyone reads flags" on public.app_flags;
drop policy if exists "admins write flags" on public.app_flags;
create policy "everyone reads flags" on public.app_flags for select using (true);
create policy "admins write flags" on public.app_flags for all to authenticated using (public.is_abyss_admin()) with check (public.is_abyss_admin());
grant select on public.app_flags to anon, authenticated;
grant insert, update, delete on public.app_flags to authenticated;
insert into public.app_flags (key, value) values ('maintenance', '{"on":false,"message":""}') on conflict do nothing;

-- 3) bans: a banned account is signed out of Abyss
create table if not exists public.banned_users (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  reason     text,
  created_at timestamptz not null default now()
);
alter table public.banned_users enable row level security;
revoke all on public.banned_users from anon, authenticated;
create or replace function public.am_i_banned() returns text
language sql security definer set search_path = public stable as $$
  select coalesce((select coalesce(reason, 'banned') from public.banned_users where user_id = auth.uid()), '')
$$;
grant execute on function public.am_i_banned() to authenticated;

-- 4) admin-only lookups and actions (each one checks you're an admin first)
create or replace function public.admin_stats() returns json
language plpgsql security definer set search_path = public, auth as $$
declare r json;
begin
  if not public.is_abyss_admin() then raise exception 'not allowed'; end if;
  select json_build_object(
    'users', (select count(*) from auth.users),
    'new_week', (select count(*) from auth.users where created_at > now() - interval '7 days'),
    'new_today', (select count(*) from auth.users where created_at > now() - interval '1 day'),
    'active_day', (select count(*) from auth.users where last_sign_in_at > now() - interval '1 day'),
    'with_name', (select count(*) from public.profiles),
    'listening', (select count(*) from public.activity where playing and updated_at > now() - interval '5 minutes'),
    'friendships', (select count(*) from public.friendships where status = 'accepted'),
    'banned', (select count(*) from public.banned_users)
  ) into r;
  return r;
exception when undefined_table then
  return json_build_object('users', (select count(*) from auth.users), 'new_week', (select count(*) from auth.users where created_at > now() - interval '7 days'),
    'new_today', (select count(*) from auth.users where created_at > now() - interval '1 day'), 'active_day', (select count(*) from auth.users where last_sign_in_at > now() - interval '1 day'),
    'with_name', (select count(*) from public.profiles), 'listening', 0, 'friendships', 0, 'banned', (select count(*) from public.banned_users));
end $$;
grant execute on function public.admin_stats() to authenticated;

create or replace function public.admin_users(q text default '', lim int default 100)
returns table (id uuid, email text, username text, avatar_url text, created_at timestamptz, last_sign_in_at timestamptz, banned boolean, ban_reason text, is_admin boolean)
language plpgsql security definer set search_path = public, auth as $$
#variable_conflict use_column
begin
  if not public.is_abyss_admin() then raise exception 'not allowed'; end if;
  return query
    select u.id, u.email::text, p.username, p.avatar_url, u.created_at, u.last_sign_in_at,
           (b.user_id is not null), b.reason, (a.user_id is not null)
    from auth.users u
    left join public.profiles p on p.id = u.id
    left join public.banned_users b on b.user_id = u.id
    left join public.abyss_admins a on a.user_id = u.id
    where coalesce(q, '') = '' or p.username ilike '%' || q || '%' or u.email ilike '%' || q || '%'
    order by u.created_at desc
    limit greatest(1, least(lim, 500));
end $$;
grant execute on function public.admin_users(text, int) to authenticated;

create or replace function public.admin_now_playing()
returns table (user_id uuid, username text, avatar_url text, track jsonb, playing boolean, updated_at timestamptz)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not public.is_abyss_admin() then raise exception 'not allowed'; end if;
  return query select a.user_id, p.username, p.avatar_url, a.track, a.playing, a.updated_at
    from public.activity a left join public.profiles p on p.id = a.user_id
    where a.updated_at > now() - interval '24 hours' order by a.playing desc, a.updated_at desc limit 100;
exception when undefined_table then return;
end $$;
grant execute on function public.admin_now_playing() to authenticated;

create or replace function public.admin_set_ban(target uuid, ban boolean, why text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_abyss_admin() then raise exception 'not allowed'; end if;
  if target = auth.uid() then raise exception 'you cannot ban yourself'; end if;
  if ban then insert into public.banned_users (user_id, reason) values (target, nullif(why, '')) on conflict (user_id) do update set reason = excluded.reason;
  else delete from public.banned_users where user_id = target; end if;
end $$;
grant execute on function public.admin_set_ban(uuid, boolean, text) to authenticated;

create or replace function public.admin_edit_profile(target uuid, new_name text default null, clear_avatar boolean default false) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_abyss_admin() then raise exception 'not allowed'; end if;
  if new_name is not null and new_name !~ '^[A-Za-z0-9._]{3,20}$' then raise exception 'bad username'; end if;
  update public.profiles set username = coalesce(new_name, username), avatar_url = case when clear_avatar then null else avatar_url end, updated_at = now() where id = target;
end $$;
grant execute on function public.admin_edit_profile(uuid, text, boolean) to authenticated;

select public.is_abyss_admin() as checked, (select count(*) from public.abyss_admins) as admins;
