-- SUPERSEDED. Do not apply. See Compatibility/REVIEW.md and ROLLOUT.md.
-- REVIEW ONLY. Never executed by the app. Do not install on production.
-- Assumptions and outstanding activation requirements are in VALIDATION.md.
-- This proposal deliberately supplies NO enable command or provenance backfill.
begin;
create schema pickdrop_cleanup;
revoke all on schema pickdrop_cleanup from public, anon, authenticated;

-- One trusted, independently verified binding per immutable object. Never infer
-- ownership from the filename, a mutable driver name, or the requesting admin.
create table pickdrop_cleanup.binding (
  path text primary key,
  bucket text not null,
  record_id uuid not null,
  kind text not null check (kind in ('pickup','delivery','receipt')),
  owner_uid uuid not null,
  object_id uuid not null unique,
  generation text not null check (generation <> ''),
  sha text not null check (sha ~ '^[0-9a-f]{64}$'),
  unique(record_id,kind),
  check (bucket = case when kind='receipt' then 'fuel-receipts' else 'ticket-photos' end),
  check (path ~ ('^'||owner_uid::text||'/'||
    case when kind='receipt' then '' else kind||'/' end||
    '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.]jpg$'))
);
create table pickdrop_cleanup.gate (
  singleton boolean primary key check (singleton),
  immutable_storage_certified boolean not null default false
);
create table pickdrop_cleanup.journal (
  path text primary key references pickdrop_cleanup.binding(path),
  exported_at timestamptz not null,
  exported_by uuid not null,
  export_session uuid not null,
  verified_sha text not null,
  permitted_by uuid,
  login_session uuid,
  expires_at timestamptz,
  permitted_at timestamptz,
  finished_at timestamptz
);
revoke all on all tables in schema pickdrop_cleanup from public, anon, authenticated;
-- Both client JWT identity and the live session must still be valid.
create function pickdrop_cleanup.active_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and public.is_pickdrop_admin() is true
    and exists (select 1 from auth.sessions s where s.user_id=auth.uid()
      and s.id=(auth.jwt()->>'session_id')::uuid
      and (s.not_after is null or s.not_after>now()))
$$;

-- Freeze the ownership graph for reviewed bindings. Every reference writer
-- and the trusted registration process must use this same transaction lock.
-- Exact canonical paths only; review legacy aliases and any other tables first.
create function pickdrop_cleanup.freeze_links() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  before_row jsonb := case when tg_op='INSERT' then '{}'::jsonb else to_jsonb(old) end;
  after_row jsonb := case when tg_op='DELETE' then '{}'::jsonb else to_jsonb(new) end;
  col text; prior text; incoming text;
begin
  foreach col in array tg_argv loop
    prior := before_row->>col; incoming := after_row->>col;
    if prior is not distinct from incoming then continue; end if;
    if incoming is not null then
      if current_setting('transaction_isolation') <> 'read committed' then
        raise exception 'Fresh reference snapshot required'; end if;
      perform pg_advisory_xact_lock(hashtextextended(incoming,133));
      if exists(select from pickdrop_cleanup.binding where path=incoming) then
        raise exception 'Immutable photo cannot be linked again';
      end if;
    end if;
    if prior is not null then
      perform pg_advisory_xact_lock(hashtextextended(prior,133));
      if exists(select from pickdrop_cleanup.binding b where b.path=prior)
         and not exists(select from pickdrop_cleanup.journal j where j.path=prior and j.finished_at is not null)
      then raise exception 'Photo still pending'; end if;
    end if;
  end loop;
  if tg_op='DELETE' then return old; end if;
  return new;
end $$;
create trigger freeze_load_links before insert or update or delete on public.pickdrop_loads
for each row execute function pickdrop_cleanup.freeze_links('pickup_photo_path','delivery_photo_path');
create trigger freeze_fuel_links before insert or update or delete on public.pickdrop_fuel
for each row execute function pickdrop_cleanup.freeze_links('receipt_path','pump_photo_path');
create trigger freeze_expense_links before insert or update or delete on public.pickdrop_expenses
for each row execute function pickdrop_cleanup.freeze_links('receipt_path');

create function pickdrop_cleanup.unique_archive(b pickdrop_cleanup.binding) returns boolean
language sql stable security definer set search_path = '' as $$
  select (case when b.kind='receipt' then
      exists(select from public.pickdrop_fuel where id=b.record_id and is_archived is true and receipt_path=b.path)
    else
      exists(select from public.pickdrop_loads where id=b.record_id and status='delivered' and is_archived is true
        and (case when b.kind='pickup' then pickup_photo_path else delivery_photo_path end)=b.path)
    end)
    and (select count(*) from (
      select 1 from public.pickdrop_loads where pickup_photo_path=b.path
      union all select 1 from public.pickdrop_loads where delivery_photo_path=b.path
      union all select 1 from public.pickdrop_fuel where receipt_path=b.path
      union all select 1 from public.pickdrop_fuel where pump_photo_path=b.path
      union all select 1 from public.pickdrop_expenses where receipt_path=b.path
    ) refs)=1
$$;

-- Private ingestion hook. No grant to the app. A trusted registrar must
-- attest the uploader/record relationship independently before invoking this.
-- Register only archived candidates, never pending driver work.
create function pickdrop_cleanup.register_verified(
  p_record uuid, p_kind text, p_path text, p_uploader uuid,
  p_object uuid, p_generation text, p_digest text
) returns void language plpgsql security definer set search_path = '' as $$
declare b pickdrop_cleanup.binding%rowtype;
begin
  if current_setting('transaction_isolation') <> 'read committed' then
    raise exception 'Fresh reference snapshot required'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_path,133));
  insert into pickdrop_cleanup.binding(path,bucket,record_id,kind,owner_uid,object_id,generation,sha)
    select o.name,o.bucket_id,p_record,p_kind,p_uploader,o.id,o.version::text,p_digest
    from storage.objects o where o.name=p_path and o.id=p_object and o.owner_id=p_uploader::text
      and o.version::text=p_generation
    returning * into b;
  if not found or pickdrop_cleanup.unique_archive(b) is not true then
    raise exception 'Cannot bind ambiguous, stale or unarchived photo'; end if;
end $$;

-- Prevent unarchive/reassignment during the removal window. Also enforce
-- administrator authorization in the same statement as a weekly archive.
create function pickdrop_cleanup.guard_archive() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.is_archived is distinct from true and new.is_archived is true
    and pickdrop_cleanup.active_admin() is not true then raise exception 'Active administrator required'; end if;
  if old.is_archived is true and
     (new.is_archived is distinct from true or new.id is distinct from old.id
      or (to_jsonb(new)->>'status') is distinct from (to_jsonb(old)->>'status')
      or (to_jsonb(new)->>'driver_name') is distinct from (to_jsonb(old)->>'driver_name'))
     and exists(select from pickdrop_cleanup.binding b left join pickdrop_cleanup.journal j using(path)
       where b.record_id=old.id and j.finished_at is null)
  then raise exception 'Pending archive is locked'; end if;
  return new;
end $$;
create trigger guard_archive before update on public.pickdrop_loads
for each row execute function pickdrop_cleanup.guard_archive();
create trigger guard_archive before update on public.pickdrop_fuel
for each row execute function pickdrop_cleanup.guard_archive();

-- Storage API deletes only. Never delete or update storage metadata via SQL.
create function pickdrop_cleanup.allowed(bucket text, key_name text, oid_value uuid, ver text, owner_value text)
returns boolean language sql stable security definer set search_path = '' as $$
  select pickdrop_cleanup.active_admin()
    and exists(select from pickdrop_cleanup.gate where immutable_storage_certified)
    and exists(select from pickdrop_cleanup.binding b join pickdrop_cleanup.journal j using(path)
      where b.bucket=$1 and b.path=$2 and b.object_id=$3 and b.generation=$4 and b.owner_uid::text=$5
        and j.verified_sha=b.sha and j.finished_at is null and j.permitted_by=auth.uid()
        and j.login_session=(auth.jwt()->>'session_id')::uuid and j.expires_at>statement_timestamp()
        and pickdrop_cleanup.unique_archive(b))
$$;
create function pickdrop_cleanup.unbound(key_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not exists(select from pickdrop_cleanup.binding where path=$1)
$$;
revoke all on all functions in schema pickdrop_cleanup from public, anon, authenticated;
grant usage on schema pickdrop_cleanup to authenticated, anon;
grant execute on function pickdrop_cleanup.unbound(text),
  pickdrop_cleanup.allowed(text,text,uuid,text,text) to authenticated, anon;

-- Restrictive rules intersect with existing permissive policies. Review
-- all bypass roles, uploads in flight, copy/move and signed URLs separately.
create policy photo_no_overwrite on storage.objects as restrictive for update to public
  using (bucket_id not in ('ticket-photos','fuel-receipts'))
  with check (bucket_id not in ('ticket-photos','fuel-receipts'));
create policy photo_no_reuse on storage.objects as restrictive for insert to public
  with check (bucket_id not in ('ticket-photos','fuel-receipts') or
    (owner_id=auth.uid()::text and split_part(name,'/',1)=auth.uid()::text and pickdrop_cleanup.unbound(name)));
create policy photo_delete_guard on storage.objects as restrictive for delete to public
  using (bucket_id not in ('ticket-photos','fuel-receipts') or
    pickdrop_cleanup.allowed(bucket_id,name,id,version::text,owner_id));
create policy photo_delete_permit on storage.objects for delete to authenticated
  using (bucket_id in ('ticket-photos','fuel-receipts') and
    pickdrop_cleanup.allowed(bucket_id,name,id,version::text,owner_id));

create function public.pickdrop_cleanup_v1(p_action text, p_record uuid, p_kind text, p_path text, p_sha text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  b pickdrop_cleanup.binding%rowtype;
  j pickdrop_cleanup.journal%rowtype;
  obj storage.objects%rowtype;
  present boolean;
  n integer;
  blocked jsonb := jsonb_build_object('state','blocked','reason','Ownership, archive, content or references not confirmed.');
begin
  if pickdrop_cleanup.active_admin() is not true then raise exception 'Active admin required'; end if;
  if not exists(select from pickdrop_cleanup.gate where immutable_storage_certified) then
    return jsonb_build_object('state','blocked','reason','Immutable storage has not been certified.');
  end if;
  if p_action is null or p_action not in ('inspect','reserve','permit','finish') then return blocked; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_path,133));
  select * into b from pickdrop_cleanup.binding
    where path=p_path and record_id=p_record and kind=p_kind for update;
  if not found or (p_action<>'inspect' and p_sha is distinct from b.sha) then return blocked; end if;
  select * into j from pickdrop_cleanup.journal where path=p_path for update;
  select * into obj from storage.objects where bucket_id=b.bucket and name=b.path;
  present := found;
  if j.finished_at is not null and not present and j.verified_sha=b.sha then
    return jsonb_build_object('state','done','sha256',b.sha);
  end if;
  if pickdrop_cleanup.unique_archive(b) is not true then return blocked; end if;
  if not present then
    -- Absence without an earlier generation-specific permit is never enough.
    if j.permitted_at is null or j.verified_sha is distinct from b.sha then return blocked; end if;
    if p_action='inspect' then return jsonb_build_object('state','absent','sha256',b.sha); end if;
    if p_action<>'finish' then return blocked; end if;
    update pickdrop_cleanup.journal set finished_at=clock_timestamp(),expires_at=null where path=b.path;
    if b.kind='receipt' then
      update public.pickdrop_fuel set receipt_path=null, receipt_saved_by_admin=true,
        receipt_saved_at=coalesce(receipt_saved_at,j.exported_at)
        where id=b.record_id and is_archived is true and receipt_path=b.path;
    elsif b.kind='pickup' then
      update public.pickdrop_loads set pickup_photo_path=null,
        pickup_photo_saved_at=coalesce(pickup_photo_saved_at,j.exported_at)
        where id=b.record_id and is_archived is true and status='delivered' and pickup_photo_path=b.path;
    else
      update public.pickdrop_loads set delivery_photo_path=null,
        delivery_photo_saved_at=coalesce(delivery_photo_saved_at,j.exported_at)
        where id=b.record_id and is_archived is true and status='delivered' and delivery_photo_path=b.path;
    end if;
    get diagnostics n = row_count;
    if n<>1 then raise exception 'Archive changed'; end if;
    return jsonb_build_object('state','done','sha256',b.sha);
  end if;
  if obj.id is distinct from b.object_id or obj.version::text is distinct from b.generation
     or obj.owner_id is distinct from b.owner_uid::text or j.finished_at is not null then return blocked; end if;
  if p_action='reserve' then
    insert into pickdrop_cleanup.journal(path,exported_at,exported_by,export_session,verified_sha)
      values(b.path,clock_timestamp(),auth.uid(),(auth.jwt()->>'session_id')::uuid,b.sha)
      on conflict(path) do update set exported_by=auth.uid(), export_session=excluded.export_session, expires_at=null, login_session=null;
    return jsonb_build_object('state','reserved','sha256',b.sha);
  elsif p_action='permit' and j.exported_by=auth.uid() and j.verified_sha=b.sha
    and j.export_session=(auth.jwt()->>'session_id')::uuid then
    update pickdrop_cleanup.journal set permitted_by=auth.uid(), login_session=(auth.jwt()->>'session_id')::uuid,
      permitted_at=clock_timestamp(), expires_at=clock_timestamp()+interval '30 seconds' where path=b.path;
    return jsonb_build_object('state','permitted','sha256',b.sha);
  end if;
  return blocked;
end $$;
revoke all on function public.pickdrop_cleanup_v1(text,uuid,text,text,text) from public, anon;
grant execute on function public.pickdrop_cleanup_v1(text,uuid,text,text,text) to authenticated;
commit;
