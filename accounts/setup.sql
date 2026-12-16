-- Study Helper accounts: run this once in your Supabase project (SQL Editor → New query → Run).
-- It creates one private row per person and makes sure nobody can read or change anyone else's.

create table if not exists public.study_data (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  data       jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  -- Keeps any one account from storing huge amounts of data.
  constraint study_data_size check (pg_column_size(data) < 5000000)
);

-- Row-level security: every query only sees the signed-in person's own row.
alter table public.study_data enable row level security;
alter table public.study_data force row level security;

drop policy if exists "Read own data"   on public.study_data;
drop policy if exists "Add own data"    on public.study_data;
drop policy if exists "Change own data" on public.study_data;
drop policy if exists "Delete own data" on public.study_data;

create policy "Read own data" on public.study_data
  for select to authenticated using ((select auth.uid()) = user_id);
create policy "Add own data" on public.study_data
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "Change own data" on public.study_data
  for update to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy "Delete own data" on public.study_data
  for delete to authenticated using ((select auth.uid()) = user_id);

-- People who aren't signed in get no access at all.
revoke all on public.study_data from anon;
grant select, insert, update, delete on public.study_data to authenticated;
