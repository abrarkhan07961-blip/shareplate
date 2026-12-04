-- SharePlate database schema (run once in Supabase SQL Editor)
create extension if not exists pgcrypto;

create table if not exists public.donations (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 host_name text not null, contact_name text not null, contact_phone text not null,
 food_type text not null check (food_type in ('Veg','Non-Veg','Both')),
 plates_left integer not null check (plates_left >= 1), pickup_time text not null,
 location text not null, food_items text not null, image_url text,
 status text not null default 'Available' check (status in ('Available','Claimed','Completed','Cancelled')),
 created_at timestamptz not null default now()
);
create table if not exists public.shelters (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 name text not null, type text not null, contact_name text not null, phone text not null,
 capacity integer not null check (capacity > 0), vehicle text not null, address text not null,
 created_at timestamptz not null default now(), unique(user_id)
);
create table if not exists public.claims (
 id uuid primary key default gen_random_uuid(), donation_id uuid not null references public.donations(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade, shelter_name text not null,
 coordinator_name text not null, phone text not null, pickup_time text not null,
 status text not null default 'Requested' check (status in ('Requested','Approved','Completed','Rejected')),
 created_at timestamptz not null default now(), unique(donation_id)
);

alter table public.donations enable row level security;
alter table public.shelters enable row level security;
alter table public.claims enable row level security;

drop policy if exists "Anyone can view available donations" on public.donations;
create policy "Anyone can view available donations" on public.donations for select using (status = 'Available' or auth.uid() = user_id);
drop policy if exists "Signed-in users create donations" on public.donations;
create policy "Signed-in users create donations" on public.donations for insert to authenticated with check (auth.uid() = user_id);
drop policy if exists "Owners update donations" on public.donations;
create policy "Owners update donations" on public.donations for update to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
drop policy if exists "Public shelter directory" on public.shelters;
create policy "Public shelter directory" on public.shelters for select using (true);
drop policy if exists "Users register one shelter" on public.shelters;
create policy "Users register one shelter" on public.shelters for insert to authenticated with check (auth.uid()=user_id);
drop policy if exists "Shelter owners update profile" on public.shelters;
create policy "Shelter owners update profile" on public.shelters for update to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
drop policy if exists "Users view own claims and donation owners view claims" on public.claims;
create policy "Users view own claims and donation owners view claims" on public.claims for select to authenticated using (auth.uid()=user_id or exists(select 1 from public.donations d where d.id=donation_id and d.user_id=auth.uid()));
drop policy if exists "Signed-in users request claims" on public.claims;
create policy "Signed-in users request claims" on public.claims for insert to authenticated with check (auth.uid()=user_id and exists(select 1 from public.donations d where d.id=donation_id and d.status='Available'));

create index if not exists donations_status_created_idx on public.donations(status,created_at desc);
create index if not exists claims_donation_idx on public.claims(donation_id);


-- PostgreSQL table privileges are separate from RLS policies.
-- These grants let the Supabase API roles reach the tables; RLS still
-- determines which rows each role can read or change.
grant usage on schema public to anon, authenticated;

grant select on public.donations to anon, authenticated;
grant insert, update on public.donations to authenticated;

grant select on public.shelters to anon, authenticated;
grant insert, update on public.shelters to authenticated;

grant select, insert on public.claims to authenticated;
