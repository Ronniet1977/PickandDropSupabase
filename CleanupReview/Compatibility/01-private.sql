-- Standalone replacement, NEVER layer over cleanup-proposal.sql.
-- Private objects only. No app triggers, bucket rules, or public RPC in this file.
begin;
create schema pd_guard;
revoke all on schema pd_guard from public, anon, authenticated;
create table pd_guard.control (
  id boolean primary key default true check(id), capture boolean not null default false,
  since_at timestamptz, until_at timestamptz, evidence text, epoch bigint not null default 0
);
insert into pd_guard.control default values;
create table pd_guard.audit (
  at_time timestamptz default clock_timestamp(), operator_name text default session_user,
  mode text not null, evidence text not null, epoch bigint not null
);
-- One permanent slot per exact path, including invalidated and consumed slots.
create table pd_guard.slot(
  path text primary key, bucket text not null, kind text not null,
  rid uuid not null, actor uuid not null, obj uuid not null, generation text not null,
  captured timestamptz not null default clock_timestamp(),
  state text not null default 'observed' check(state in ('observed','ready','reserved','issued','done','hold')),
  sha text check(sha ~ '^[0-9a-f]{64}$'), registered timestamptz,
  exported timestamptz, admin_id uuid, sid uuid, epoch bigint,
  expires timestamptz, first_issue timestamptz, finished timestamptz,
  check(kind in ('pickup','delivery','receipt')),
  check(bucket=case when kind='receipt' then 'fuel-receipts' else 'ticket-photos' end),
  check(generation <> '')
);
create index slot_work on pd_guard.slot(state,path);
create function pd_guard.canonical(k text, p text) returns boolean language sql immutable
set search_path='' as $$
 select k in ('pickup','delivery','receipt') and p ~
 ('^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}/' ||
  case when k='receipt' then '' else k||'/' end ||
  '[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}[.]jpg$')
$$;
create function pd_guard.admin_ok() returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and public.is_pickdrop_admin() is true and exists(
 select from auth.sessions s where s.id=(auth.jwt()->>'session_id')::uuid and s.user_id=auth.uid()
 and (s.not_after is null or s.not_after>statement_timestamp()))
$$;
create function pd_guard.valid_link(s pd_guard.slot, require_archive boolean default true) returns boolean language sql security definer set search_path='' as $$
 select pd_guard.canonical(s.kind,s.path) and split_part(s.path,'/',1)=s.actor::text
 and case when s.kind='receipt' then exists(select from public.pickdrop_fuel
    where id=s.rid and (not require_archive or is_archived is true) and receipt_path=s.path)
 else exists(select from public.pickdrop_loads where id=s.rid and status='delivered' and (not require_archive or is_archived is true)
    and (case when s.kind='pickup' then pickup_photo_path else delivery_photo_path end)=s.path) end
 and (select count(*) from (
    select 1 from public.pickdrop_loads where pickup_photo_path=s.path
    union all select 1 from public.pickdrop_loads where delivery_photo_path=s.path
    union all select 1 from public.pickdrop_fuel where pump_photo_path=s.path
    union all select 1 from public.pickdrop_fuel where receipt_path=s.path
    union all select 1 from public.pickdrop_expenses where receipt_path=s.path
 ) q)=1
$$;
create function pd_guard.same_object(s pd_guard.slot) returns boolean language sql security definer set search_path='' as $$
 select exists(select from storage.objects where bucket_id=s.bucket and name=s.path and id=s.obj
 and owner_id=s.actor::text and version::text=s.generation)
$$;
-- Keyset scan. Private worker cannot invent a record or choose its owner.
create function pd_guard.queue(after_key text) returns table(path text, bucket text, object_id uuid, generation text)
language sql security definer set search_path='' as $$
 select s.path,s.bucket,s.obj,s.generation from pd_guard.slot s
 where s.state='observed' and s.path>after_key and exists(select from pd_guard.control where capture)
   and pd_guard.same_object(s) and pd_guard.valid_link(s,false)
 order by s.path limit 50
$$;
create function pd_guard.register(p text, oid_in uuid, ver text, digest text) returns boolean
language plpgsql security definer set search_path='' as $$
declare s pd_guard.slot;
begin
 select * into s from pd_guard.slot where path=p for update;
 if not found or s.obj is distinct from oid_in or s.generation is distinct from ver
 or digest is null or digest !~ '^[a-f0-9]{64}$' or pd_guard.same_object(s) is not true
 or not exists(select from pd_guard.control where capture) or pd_guard.valid_link(s,false) is not true then return false; end if;
 if s.state<>'observed' then return s.state='ready' and s.sha=digest; end if;
 update pd_guard.slot set state='ready',sha=digest,registered=clock_timestamp() where path=p;
 return true;
end $$;
revoke all on all tables in schema pd_guard from public,anon,authenticated;
revoke all on all functions in schema pd_guard from public,anon,authenticated;
-- NOLOGIN grant group. Attach only to a separate private registrar principal.
create role pd_registrar nologin noinherit;
grant usage on schema pd_guard to pd_registrar;
grant execute on function pd_guard.queue(text),pd_guard.register(text,uuid,text,text) to pd_registrar;
commit;
