-- Abyss: friends, friend activity and Jams.
-- Paste all of this into Supabase > SQL Editor > New query, then press Run. Safe to run more than once.
-- Needs abyss-profiles-setup.sql first (usernames).

-- 1) Friends: a request from one account to another; accepted requests are friendships
create table if not exists public.friendships (
  id         bigint generated always as identity primary key,
  requester  uuid not null references auth.users(id) on delete cascade,
  addressee  uuid not null references auth.users(id) on delete cascade,
  status     text not null default 'pending' check (status in ('pending','accepted')),
  created_at timestamptz not null default now(),
  check (requester <> addressee)
);
-- one row per pair, whichever way round it was sent
create unique index if not exists friendships_pair on public.friendships (least(requester, addressee), greatest(requester, addressee));

alter table public.friendships enable row level security;
drop policy if exists "see own friendships" on public.friendships;
drop policy if exists "send friend request" on public.friendships;
drop policy if exists "accept friend request" on public.friendships;
drop policy if exists "remove friendship" on public.friendships;
create policy "see own friendships" on public.friendships for select to authenticated
  using (auth.uid() in (requester, addressee));
create policy "send friend request" on public.friendships for insert to authenticated
  with check (auth.uid() = requester and status = 'pending');
create policy "accept friend request" on public.friendships for update to authenticated
  using (auth.uid() = addressee) with check (auth.uid() = addressee and status = 'accepted');
create policy "remove friendship" on public.friendships for delete to authenticated
  using (auth.uid() in (requester, addressee));
grant select, insert, update, delete on public.friendships to authenticated;

-- are these two accounts friends? (used by the activity rules below)
create or replace function public.abyss_are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.friendships f where f.status = 'accepted'
    and ((f.requester = a and f.addressee = b) or (f.requester = b and f.addressee = a)))
$$;
revoke all on function public.abyss_are_friends(uuid, uuid) from public;
grant execute on function public.abyss_are_friends(uuid, uuid) to authenticated;

-- 2) Friend activity: what each account is playing right now (only friends can read it)
create table if not exists public.activity (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  track      jsonb,
  playing    boolean not null default false,
  jam        text,
  updated_at timestamptz not null default now()
);
alter table public.activity add column if not exists jam text;
alter table public.activity enable row level security;
drop policy if exists "read own or friends activity" on public.activity;
drop policy if exists "write own activity" on public.activity;
drop policy if exists "update own activity" on public.activity;
drop policy if exists "delete own activity" on public.activity;
create policy "read own or friends activity" on public.activity for select to authenticated
  using (auth.uid() = user_id or public.abyss_are_friends(auth.uid(), user_id));
create policy "write own activity" on public.activity for insert to authenticated with check (auth.uid() = user_id);
create policy "update own activity" on public.activity for update to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "delete own activity" on public.activity for delete to authenticated using (auth.uid() = user_id);
grant select, insert, update, delete on public.activity to authenticated;

-- Jams need no table: everyone in a Jam talks over a Supabase Realtime channel named after its code.

-- show what's there
select (select count(*) from public.friendships) as friendships, (select count(*) from public.activity) as activity_rows;
