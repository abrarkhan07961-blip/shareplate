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


-- Safely create a claim, or recover a previous successful insert by the same user.
create or replace function public.request_food_claim(
  p_donation_id uuid,
  p_shelter_name text,
  p_coordinator_name text,
  p_phone text,
  p_pickup_time text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_status text;
  v_existing_user uuid;
  v_claim_id uuid;
begin
  if v_user_id is null then
    raise exception 'Please sign in before requesting a pickup.';
  end if;

  if nullif(trim(p_shelter_name), '') is null
     or nullif(trim(p_coordinator_name), '') is null
     or nullif(trim(p_phone), '') is null
     or nullif(trim(p_pickup_time), '') is null then
    raise exception 'Please complete all claim details.';
  end if;

  select status into v_status
  from public.donations
  where id = p_donation_id
  for update;

  if not found then
    raise exception 'This food listing no longer exists.';
  end if;

  select id, user_id into v_claim_id, v_existing_user
  from public.claims
  where donation_id = p_donation_id;

  if v_claim_id is not null then
    if v_existing_user <> v_user_id then
      raise exception 'This food listing already has a pickup request.';
    end if;
    update public.donations set status = 'Claimed' where id = p_donation_id;
    return v_claim_id;
  end if;

  if v_status <> 'Available' then
    raise exception 'This food listing is not available for claiming.';
  end if;

  insert into public.claims (
    donation_id, user_id, shelter_name, coordinator_name, phone, pickup_time
  ) values (
    p_donation_id, v_user_id, trim(p_shelter_name),
    trim(p_coordinator_name), trim(p_phone), trim(pickup_time)
  )
  returning id into v_claim_id;

  update public.donations set status = 'Claimed' where id = p_donation_id;
  return v_claim_id;
end;
$$;

revoke all on function public.request_food_claim(uuid, text, text, text, text) from public;
grant execute on function public.request_food_claim(uuid, text, text, text, text) to authenticated;


-- Add map coordinates to existing donation listings.
-- Nullable columns keep all previously created listings and manual addresses working.
alter table public.donations
  add column if not exists latitude double precision,
  add column if not exists longitude double precision;

-- Validate coordinates when a map pin is supplied; allow both values to remain null.
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'donations_latitude_range_check'
      and conrelid = 'public.donations'::regclass
  ) then
    alter table public.donations
      add constraint donations_latitude_range_check
      check (latitude is null or latitude between -90 and 90);
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'donations_longitude_range_check'
      and conrelid = 'public.donations'::regclass
  ) then
    alter table public.donations
      add constraint donations_longitude_range_check
      check (longitude is null or longitude between -180 and 180);
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'donations_coordinates_pair_check'
      and conrelid = 'public.donations'::regclass
  ) then
    alter table public.donations
      add constraint donations_coordinates_pair_check
      check ((latitude is null and longitude is null) or
             (latitude is not null and longitude is not null));
  end if;
end $$;


-- Restrict stored map pins to SharePlate's initial Mysuru service-area rectangle.
-- Keep address-only legacy rows (both coordinates NULL) valid.
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'donations_mysuru_service_area_check'
      and conrelid = 'public.donations'::regclass
  ) then
    alter table public.donations
      add constraint donations_mysuru_service_area_check
      check (
        (latitude is null and longitude is null)
        or
        (latitude between 12.19 and 12.40
         and longitude between 76.54 and 76.75)
      );
  end if;
end $$;
