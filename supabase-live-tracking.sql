-- SharePlate: consent-based live pickup tracking (additive migration)
-- Keeps donations, shelters, and claims intact. Run after supabase-schema.sql.

-- The donation form already submits these optional coordinates.
alter table public.donations
  add column if not exists latitude double precision,
  add column if not exists longitude double precision;

-- One latest location per approved pickup. No location is stored until sharing starts.
create table if not exists public.pickup_tracking (
  claim_id uuid primary key references public.claims(id) on delete cascade,
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  is_sharing boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.pickup_tracking enable row level security;
grant select, insert, update on public.pickup_tracking to authenticated;

drop policy if exists "Pickup participants view live location" on public.pickup_tracking;
create policy "Pickup participants view live location"
  on public.pickup_tracking for select to authenticated
  using (
    exists (
      select 1
      from public.claims c
      join public.donations d on d.id = c.donation_id
      where c.id = claim_id
        and (c.user_id = auth.uid() or d.user_id = auth.uid())
    )
  );

drop policy if exists "Approved pickup user starts location sharing" on public.pickup_tracking;
create policy "Approved pickup user starts location sharing"
  on public.pickup_tracking for insert to authenticated
  with check (
    is_sharing = true
    and exists (
      select 1 from public.claims c
      where c.id = claim_id
        and c.user_id = auth.uid()
        and c.status = 'Approved'
    )
  );

drop policy if exists "Approved pickup user updates own location" on public.pickup_tracking;
create policy "Approved pickup user updates own location"
  on public.pickup_tracking for update to authenticated
  using (
    exists (
      select 1 from public.claims c
      where c.id = claim_id
        and c.user_id = auth.uid()
        and c.status = 'Approved'
    )
  )
  with check (
    exists (
      select 1 from public.claims c
      where c.id = claim_id
        and c.user_id = auth.uid()
        and c.status = 'Approved'
    )
  );

-- Only the donation owner can approve a request. The existing Requested/Approved
-- claim statuses are reused; no existing table or status is replaced.
create or replace function public.approve_food_claim(p_claim_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'Please sign in first.';
  end if;

  update public.claims c
     set status = 'Approved'
    from public.donations d
   where c.id = p_claim_id
     and d.id = c.donation_id
     and d.user_id = auth.uid()
     and c.status = 'Requested';

  if not found then
    raise exception 'This request cannot be approved. Refresh and check that you own the donation and it is still pending.';
  end if;
end;
$$;

-- Donor rejection releases the listing for another request and disables tracking.
create or replace function public.reject_food_claim(p_claim_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_donation_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Please sign in first.';
  end if;

  select c.donation_id into v_donation_id
    from public.claims c
    join public.donations d on d.id = c.donation_id
   where c.id = p_claim_id
     and d.user_id = auth.uid()
     and c.status in ('Requested', 'Approved')
   for update of c, d;

  if v_donation_id is null then
    raise exception 'This request cannot be rejected.';
  end if;

  update public.claims set status = 'Rejected' where id = p_claim_id;
  update public.donations set status = 'Available' where id = v_donation_id;
  update public.pickup_tracking set is_sharing = false, updated_at = now()
   where claim_id = p_claim_id;
end;
$$;

-- Either pickup participant may mark the handoff complete; tracking is stopped.
create or replace function public.complete_food_pickup(p_claim_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_donation_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Please sign in first.';
  end if;

  select c.donation_id into v_donation_id
    from public.claims c
    join public.donations d on d.id = c.donation_id
   where c.id = p_claim_id
     and (c.user_id = auth.uid() or d.user_id = auth.uid())
     and c.status = 'Approved'
   for update of c, d;

  if v_donation_id is null then
    raise exception 'This approved pickup cannot be completed.';
  end if;

  update public.claims set status = 'Completed' where id = p_claim_id;
  update public.donations set status = 'Completed' where id = v_donation_id;
  update public.pickup_tracking set is_sharing = false, updated_at = now()
   where claim_id = p_claim_id;
end;
$$;

revoke all on function public.approve_food_claim(uuid) from public;
revoke all on function public.reject_food_claim(uuid) from public;
revoke all on function public.complete_food_pickup(uuid) from public;
grant execute on function public.approve_food_claim(uuid) to authenticated;
grant execute on function public.reject_food_claim(uuid) to authenticated;
grant execute on function public.complete_food_pickup(uuid) to authenticated;

-- Enable Supabase Realtime for the latest-location row, without failing if
-- this table is already in the publication.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
        where pubname = 'supabase_realtime'
          and schemaname = 'public'
          and tablename = 'pickup_tracking'
     ) then
    alter publication supabase_realtime add table public.pickup_tracking;
  end if;
end;
$$;


-- Return only pickups in which the signed-in user is the requester or donor.
-- SECURITY DEFINER avoids exposing claimed donation rows through the public
-- donations SELECT policy; authorization is still restricted by auth.uid().
create or replace function public.get_my_pickup_requests()
returns table (
  claim_id uuid,
  donation_id uuid,
  requester_id uuid,
  donor_id uuid,
  shelter_name text,
  coordinator_name text,
  phone text,
  pickup_time text,
  claim_status text,
  host_name text,
  donation_location text,
  donation_latitude double precision,
  donation_longitude double precision
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select c.id, c.donation_id, c.user_id, d.user_id,
         c.shelter_name, c.coordinator_name, c.phone, c.pickup_time,
         c.status, d.host_name, d.location, d.latitude, d.longitude
    from public.claims c
    join public.donations d on d.id = c.donation_id
   where auth.uid() is not null
     and (c.user_id = auth.uid() or d.user_id = auth.uid())
   order by c.created_at desc;
$$;

revoke all on function public.get_my_pickup_requests() from public;
grant execute on function public.get_my_pickup_requests() to authenticated;
