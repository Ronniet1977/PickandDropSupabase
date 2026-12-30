-- Only for the disposable, Unix-socket cluster in this suite.
do $$begin if current_database()<>'pd_storage' or current_setting('listen_addresses')<>'' or
 inet_server_addr() is not null then raise exception 'Fixture only'; end if; end$$;
create schema auth;
create table auth.sessions(id uuid primary key,user_id uuid,not_after timestamptz);
create function auth.jwt() returns jsonb language sql stable as $$
 select nullif(current_setting('request.jwt.claims',true),'')::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$select (auth.jwt()->>'sub')::uuid$$;
create function public.is_pickdrop_admin() returns boolean language sql stable as $$select auth.uid()='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid$$;
grant usage on schema auth to authenticated,anon;
insert into storage.buckets(id,name) values('ticket-photos','ticket-photos'),('fuel-receipts','fuel-receipts');
create policy fixture_read on storage.objects for select to authenticated using(true);
create policy fixture_insert on storage.objects for insert to authenticated with check(true);
create policy fixture_update on storage.objects for update to authenticated using(true) with check(true);
create policy fixture_legacy on storage.objects for all to anon using(bucket_id='fuel-receipts') with check(bucket_id='fuel-receipts');
create table public.pickdrop_drivers(name text,is_active boolean,auth_user_id uuid);
create table public.pickdrop_loads(id uuid primary key, driver_name text, status text, is_archived boolean default false,
 pickup_photo_path text,delivery_photo_path text,pickup_photo_saved_at timestamptz,delivery_photo_saved_at timestamptz,
 truck_number text,created_at timestamptz,pickup_location text,dropoff_location text,pickup_ticket_number text,
 delivery_ticket_number text,pickup_tons numeric,delivery_tons numeric,picked_up_at timestamptz,delivered_at timestamptz,
 billing_type text,rate_per_ton numeric,fuel_surcharge_per_ton numeric,rate_per_load numeric,rate_per_hour numeric,billable_hours numeric);
create table public.pickdrop_fuel(id uuid primary key,driver_name text,is_archived boolean default false,
 receipt_path text,pump_photo_path text,receipt_saved_by_admin boolean,receipt_saved_at timestamptz,amount numeric,
 truck_number text,created_at timestamptz,odometer_miles numeric,gallons numeric,price_per_gallon numeric);
create table public.pickdrop_expenses(id uuid primary key,receipt_path text);
grant select,insert,update on public.pickdrop_loads,public.pickdrop_fuel to authenticated;
insert into auth.sessions values('11111111-1111-1111-1111-111111111111','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',null),
('22222222-2222-2222-2222-222222222222','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',null);
insert into pickdrop_drivers values('Fixture',true,'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
