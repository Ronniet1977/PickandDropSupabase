-- AFTER legacy retirement only. Observe at original authenticated linkage.
-- Never infer a historical link from a driver name. No backfill.
begin;
create function pd_guard.link_change() returns trigger
language plpgsql security definer set search_path='' as $$
declare
 a jsonb := case when tg_op='INSERT' then '{}'::jsonb else to_jsonb(old) end;
 b jsonb := case when tg_op='DELETE' then '{}'::jsonb else to_jsonb(new) end;
 col text; x text; y text; k text; u uuid; bucket_name text; existing pd_guard.slot;
begin
 -- Only a false-to-true archive transition is privileged. Unrelated edits,
 -- readable history and already archived records do not require this check.
 if tg_table_name in ('pickdrop_loads','pickdrop_fuel') and b->>'is_archived'='true'
    and (a->>'is_archived') is distinct from 'true'
    and exists(select from pd_guard.control where capture)
    and pd_guard.admin_ok() is not true then raise exception 'Administrator required to archive'; end if;
 foreach col in array tg_argv loop
   x:=a->>col; y:=b->>col;
   -- No guard on amounts, tonnage, rates, name changes or ordinary archive writes.
   if x is not null and (x is distinct from y or a->>'id' is distinct from b->>'id'
     or (a->>'is_archived'='true' and (b->>'is_archived' is distinct from 'true'
       or a->>'status' is distinct from b->>'status'))) then
     select * into existing from pd_guard.slot where path=x for update;
     if found and existing.state='issued' then raise exception 'Photo removal unresolved; reconcile before altering link'; end if;
     if found and existing.state not in ('done','hold') then
       update pd_guard.slot set state='hold' where path=x;
     end if;
   end if;
   if y is null or y is not distinct from x then continue; end if;
   -- Catch aliases in other columns, including pump and expense references.
   if not (pd_guard.canonical('pickup',y) or pd_guard.canonical('delivery',y)
       or pd_guard.canonical('receipt',y)) then continue; end if;
   if current_setting('transaction_isolation') <> 'read committed' then raise exception 'Read committed required'; end if;
   perform pg_advisory_xact_lock(hashtextextended(y,133));
   select * into existing from pd_guard.slot where path=y for update;
   if found then
     if existing.state in ('issued','done') then raise exception 'Protected photo key'; end if;
     update pd_guard.slot set state='hold' where path=y;
     continue;
   end if;
   if not exists(select from pd_guard.control where capture) then continue; end if;
   k:=case when tg_table_name='pickdrop_loads' and tg_op='INSERT' and col='pickup_photo_path' then 'pickup'
           when tg_table_name='pickdrop_loads' and tg_op='UPDATE' and col='delivery_photo_path'
              and x is null and b->>'status'='delivered' then 'delivery'
           when tg_table_name='pickdrop_fuel' and tg_op='INSERT' and col='receipt_path' then 'receipt' end;
   if k is null or pd_guard.canonical(k,y) is not true or b->>'is_archived' is distinct from 'false' then continue; end if;
   u:=auth.uid();
   if u is null or split_part(y,'/',1)<>u::text or not exists(
      select from auth.sessions where user_id=u and id=(auth.jwt()->>'session_id')::uuid
      and (not_after is null or not_after>clock_timestamp())) then continue; end if;
   -- Only the verified original attaching user, never an edited driver name.
   -- Require a single active account for the original assignment as well.
   if (select count(*) from public.pickdrop_drivers where name=b->>'driver_name')<>1
      or not exists(select from public.pickdrop_drivers where is_active is true
      and name=b->>'driver_name' and auth_user_id=u) then continue; end if;
   bucket_name:=case when k='receipt' then 'fuel-receipts' else 'ticket-photos' end;
   insert into pd_guard.slot(path,bucket,kind,rid,actor,obj,generation)
   select y,bucket_name,k,(b->>'id')::uuid,u,o.id,o.version::text from storage.objects o
   where o.created_at >= (select since_at from pd_guard.control where capture)
     and o.bucket_id=bucket_name and o.name=y and o.owner_id=u::text and nullif(o.version::text,'') is not null;
 end loop;
 return null;
end $$;
revoke all on function pd_guard.link_change() from public,anon,authenticated;
create trigger pd_load_links after insert or update or delete on public.pickdrop_loads
for each row execute function pd_guard.link_change('pickup_photo_path','delivery_photo_path');
create trigger pd_fuel_links after insert or update or delete on public.pickdrop_fuel
for each row execute function pd_guard.link_change('receipt_path','pump_photo_path');
create trigger pd_expense_links after insert or update or delete on public.pickdrop_expenses
for each row execute function pd_guard.link_change('receipt_path');
commit;
