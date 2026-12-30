-- Only after validating production-equivalent RLS, bypass roles, storage
-- immutability and reference coverage in isolation. Installs DISARMED.
begin;
create function pd_guard.protected(b text,p text) returns boolean language sql immutable set search_path='' as $$
 select case when b='fuel-receipts' then pd_guard.canonical('receipt',p)
 when b='ticket-photos' then pd_guard.canonical('pickup',p) or pd_guard.canonical('delivery',p)
 else false end
$$;
create function pd_guard.new_key(b text,p text,u text) returns boolean
language sql security definer set search_path='' as $$
 select not pd_guard.protected(b,p) or (auth.uid()::text=u and split_part(p,'/',1)=u
   and not exists(select from pd_guard.slot where path=p))
$$;
create function pd_guard.can_remove(b text,p text,i uuid,v text,u text) returns boolean
language plpgsql security definer set search_path='' as $$
declare s pd_guard.slot; g pd_guard.control;
begin
 if pd_guard.admin_ok() is not true then return false; end if;
 select * into g from pd_guard.control where id for share;
 select * into s from pd_guard.slot where path=p for share;
 return found and g.until_at>clock_timestamp() and g.epoch=s.epoch and s.state='issued'
   and s.admin_id=auth.uid() and s.sid=(auth.jwt()->>'session_id')::uuid and s.expires>clock_timestamp()
   and s.bucket=b and s.obj=i and s.generation=v and s.actor::text=u
   and s.sha is not null and s.exported is not null and pd_guard.valid_link(s);
end $$;
-- One restrictive policy per command. Noncanonical Build 132 keys are outside
-- this namespace. No new permissive policy for reads, inserts or updates.
create policy pd_new on storage.objects as restrictive for insert to public
 with check(pd_guard.new_key(bucket_id,name,owner_id));
create policy pd_fixed on storage.objects as restrictive for update to public
 using(not pd_guard.protected(bucket_id,name)) with check(not pd_guard.protected(bucket_id,name));
create policy pd_delete_guard on storage.objects as restrictive for delete to public
 using(not pd_guard.protected(bucket_id,name) or pd_guard.can_remove(bucket_id,name,id,version::text,owner_id));
create policy pd_permitted on storage.objects for delete to authenticated
 using(pd_guard.protected(bucket_id,name) and pd_guard.can_remove(bucket_id,name,id,version::text,owner_id));

create function public.pickdrop_cleanup_v1(p_action text,p_record uuid,p_kind text,p_path text,p_sha text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s pd_guard.slot; g pd_guard.control; session_key uuid:=(auth.jwt()->>'session_id')::uuid;
 denied jsonb:=jsonb_build_object('state','blocked','reason','No verified exclusive immutable photo authorization.');
 n integer;
begin
 if pd_guard.admin_ok() is not true or session_key is null then raise exception 'Active administrator required'; end if;
 if current_setting('transaction_isolation')<>'read committed' then return denied; end if;
 select * into g from pd_guard.control where id for share;
 if p_action='finish' then
   -- Keep the business-row -> slot lock order used by ordinary writers.
   if p_kind='receipt' then perform from public.pickdrop_fuel where id=p_record for update;
   else perform from public.pickdrop_loads where id=p_record for update; end if;
 end if;
 select * into s from pd_guard.slot where path=p_path and kind=p_kind and rid=p_record for update;
 -- Registration may overlap export. Only an already archived, unambiguous
 -- observed slot can ask this caller to wait. Never infer proof from p_sha.
 if found and p_action='reserve' and s.state='observed' and g.capture
    and g.until_at>clock_timestamp() and pd_guard.same_object(s) and pd_guard.valid_link(s) then
   return jsonb_build_object('state','registering');
 end if;
 if not found or s.sha is null or s.state='hold' or p_action is null
 or (p_action<>'inspect' and s.sha is distinct from p_sha) then return denied; end if;
 if not exists(select from storage.objects where bucket_id=s.bucket and name=p_path) then
   if s.state='done' and p_action in ('inspect','finish') then
     return jsonb_build_object('state','done','sha256',s.sha);
   end if;
   if s.state<>'issued' or s.first_issue is null or s.exported is null
      or pd_guard.valid_link(s) is not true then return denied; end if;
   if p_action='inspect' then return jsonb_build_object('state','absent','sha256',s.sha); end if;
   if p_action<>'finish' then return denied; end if;
   -- Finish is deliberately available after disarm. No deletion here.
   update pd_guard.slot set state='done',finished=clock_timestamp(),expires=null where path=p_path;
   if p_kind='receipt' then
     update public.pickdrop_fuel set receipt_path=null,receipt_saved_by_admin=true,
       receipt_saved_at=coalesce(receipt_saved_at,s.exported)
       where id=p_record and is_archived is true and receipt_path=p_path;
   elsif p_kind='pickup' then
     update public.pickdrop_loads set pickup_photo_path=null,pickup_photo_saved_at=coalesce(pickup_photo_saved_at,s.exported)
       where id=p_record and status='delivered' and is_archived is true and pickup_photo_path=p_path;
   else
     update public.pickdrop_loads set delivery_photo_path=null,delivery_photo_saved_at=coalesce(delivery_photo_saved_at,s.exported)
       where id=p_record and status='delivered' and is_archived is true and delivery_photo_path=p_path;
   end if;
   get diagnostics n=row_count;
   if n<>1 then raise exception 'Archive changed'; end if;
   return jsonb_build_object('state','done','sha256',s.sha);
 end if;
 if g.until_at is null or g.until_at<=clock_timestamp() or g.capture is not true then
   return jsonb_build_object('state','blocked','reason','Cleanup disarmed.');
 end if;
 if pd_guard.same_object(s) is not true or pd_guard.valid_link(s) is not true then return denied; end if;
 if p_action='reserve' and s.state in ('ready','reserved','issued') then
   if s.expires>clock_timestamp() and s.epoch=g.epoch then return denied; end if;
   -- Preserve issued state across lost responses. A second reserve cancels any old token.
   update pd_guard.slot set state=case when first_issue is null then 'reserved' else 'issued' end,
      admin_id=auth.uid(),sid=session_key,epoch=g.epoch,exported=coalesce(exported,clock_timestamp()),
      expires=null where path=p_path;
   return jsonb_build_object('state','reserved','sha256',s.sha);
 elsif p_action='permit' and s.state in ('reserved','issued') and s.expires is null
   and s.sid=session_key and s.admin_id=auth.uid() and s.epoch=g.epoch and s.exported is not null then
   update pd_guard.slot set state='issued',first_issue=coalesce(first_issue,clock_timestamp()),
     expires=least(g.until_at,clock_timestamp()+interval '30 seconds') where path=p_path;
   return jsonb_build_object('state','permitted','sha256',s.sha);
 end if;
 return denied;
end $$;

-- Owner-only, short-lived activation. Require explicit evidence from external
-- staging/change review. There is intentionally no invocation in the package.
create function pd_guard.control_mode(requested text,ref text,ttl_seconds integer default 0)
returns void language plpgsql security definer set search_path='' as $$
declare e bigint;
begin
 perform from pd_guard.control where id for update;
 if requested is null or requested not in ('observe','arm','off') or coalesce(length(trim(ref)),0)<12
 then raise exception 'Mode and review evidence required'; end if;
 if requested='arm' and (ttl_seconds is null or ttl_seconds not between 1 and 900
   or not exists(select from pd_guard.control where capture)
   or not exists(select from pd_guard.slot where state in ('observed','ready','reserved','issued'))
   or not exists(select from pg_catalog.pg_class where oid='storage.objects'::regclass and relrowsecurity)
   or exists(select from pg_catalog.pg_class where oid='storage.objects'::regclass
       and pg_catalog.pg_has_role('authenticated',relowner,'MEMBER'))
   or exists(select from pg_catalog.pg_roles where rolname in ('authenticated','anon') and (rolsuper or rolbypassrls))
   or (select count(*) from pg_catalog.pg_policy where polrelid='storage.objects'::regclass
       and polname in ('pd_new','pd_fixed','pd_delete_guard') and not polpermissive)<>3
   or (select count(*) from pg_catalog.pg_trigger where
       (tgrelid,tgname) in (('public.pickdrop_loads'::regclass,'pd_load_links'),
       ('public.pickdrop_fuel'::regclass,'pd_fuel_links'),('public.pickdrop_expenses'::regclass,'pd_expense_links'))
       and tgenabled in ('O','A'))<>3)
 then raise exception 'Arming prerequisites not satisfied'; end if;
 update pd_guard.control set capture=requested<>'off',epoch=epoch+1,evidence=ref,
   since_at=case when requested='off' then null when not capture then clock_timestamp() else since_at end,
   until_at=case when requested='arm' then clock_timestamp()+make_interval(secs=>ttl_seconds) end
 where id returning epoch into e;
 insert into pd_guard.audit(mode,evidence,epoch) values(requested,ref,e);
end $$;
-- Operator-only incident release. Require a disarmed, drained service and
-- independent confirmation that the original still exists. Never unlock absence.
create function pd_guard.hold_intact(p text,ref text) returns void language plpgsql
security definer set search_path='' as $$
declare s pd_guard.slot; g pd_guard.control;
begin
 select * into g from pd_guard.control where id for update;
 select * into s from pd_guard.slot where path=p for update;
 if not found or g.capture or g.until_at is not null or coalesce(length(trim(ref)),0)<12
    or s.state<>'issued' or coalesce(s.expires,now())>clock_timestamp()
    or pd_guard.same_object(s) is not true then raise exception 'Not safe to release'; end if;
 update pd_guard.slot set state='hold',expires=null where path=p;
 insert into pd_guard.audit(mode,evidence,epoch) values('hold',ref||' object '||s.obj::text,g.epoch);
end $$;
revoke all on function public.pickdrop_cleanup_v1(text,uuid,text,text,text) from public,anon;
grant execute on function public.pickdrop_cleanup_v1(text,uuid,text,text,text) to authenticated;
revoke all on all functions in schema pd_guard from public,anon,authenticated;
grant usage on schema pd_guard to authenticated,anon;
grant execute on function pd_guard.protected(text,text),pd_guard.canonical(text,text),
  pd_guard.new_key(text,text,text),pd_guard.can_remove(text,text,uuid,text,text) to authenticated,anon;
commit;
