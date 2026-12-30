-- Only for disposable cluster started by run-tests.sh
do $$begin if current_database()<>'pd_fixture' or inet_server_addr() is not null or
 current_setting('listen_addresses')<>'' then raise exception 'Fixture only'; end if; end$$;
create role anon;
create role authenticated;
create schema storage;
create schema auth;
create table auth.sessions(id uuid primary key,user_id uuid,not_after timestamptz);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('fixture.uid',true),'')::uuid$$;
create function auth.jwt() returns jsonb language sql stable as $$select jsonb_build_object('session_id',current_setting('fixture.sid',true))$$;
create function public.is_pickdrop_admin() returns boolean language sql stable as $$select auth.uid()='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid$$;
create table storage.objects(created_at timestamptz default clock_timestamp(),id uuid primary key default gen_random_uuid(),bucket_id text,name text,owner_id text,version text,unique(bucket_id,name));
alter table storage.objects enable row level security;
create policy mock_original on storage.objects for all to authenticated,anon using(true) with check(true);
grant usage on schema storage,auth to authenticated,anon;
grant select,insert,update,delete on storage.objects to anon,authenticated;
create table public.pickdrop_drivers(name text,is_active boolean,auth_user_id uuid);
create table public.pickdrop_loads(id uuid primary key, driver_name text, status text, is_archived boolean default false,
 pickup_photo_path text,delivery_photo_path text,pickup_photo_saved_at timestamptz,delivery_photo_saved_at timestamptz,tons numeric);
create table public.pickdrop_fuel(id uuid primary key,driver_name text,is_archived boolean default false,
 receipt_path text,pump_photo_path text,receipt_saved_by_admin boolean,receipt_saved_at timestamptz,amount numeric);
create table public.pickdrop_expenses(id uuid primary key,receipt_path text);
insert into auth.sessions values('11111111-1111-1111-1111-111111111111','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',null),
('22222222-2222-2222-2222-222222222222','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',null),
('33333333-3333-3333-3333-333333333333','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',null);
insert into pickdrop_drivers values('Fixture',true,'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
