-- SharePlate: add precise map coordinates to food donations
-- Run once in Supabase Dashboard -> SQL Editor.
alter table public.donations
  add column if not exists latitude double precision,
  add column if not exists longitude double precision;

-- Coordinates are optional for older listings; new map-picked listings save both.
