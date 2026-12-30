do $$begin if current_database()<>'pd_fixture' then raise exception 'Fixture only'; end if; end$$;
select pd_guard.control_mode('observe','fixture provenance only');
set fixture.uid='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
set fixture.sid='11111111-1111-1111-1111-111111111111';
set role anon;
insert into storage.objects(bucket_id,name,version) values ('fuel-receipts','Fixture_Name/CC64D790-6462-4CBE-A63C-85FDDB1EFEAD.jpg','v1')
 on conflict(bucket_id,name) do update set version='v2';
insert into storage.objects(bucket_id,name,version) values
 ('fuel-receipts','Fixture_Name/CC64D790-6462-4CBE-A63C-85FDDB1EFEAD.jpg','v1')
 on conflict(bucket_id,name) do update set version='repeated';
update storage.objects set version='v2' where name='Fixture_Name/CC64D790-6462-4CBE-A63C-85FDDB1EFEAD.jpg';
reset role;
set role authenticated;
insert into storage.objects(bucket_id,name,owner_id,version)
 select case when i<=2 then 'ticket-photos' else 'fuel-receipts' end, auth.uid()::text||'/'||
 case i when 1 then 'pickup/' when 2 then 'delivery/' else '' end||
 '10000000-0000-0000-0000-00000000000'||i||'.jpg',auth.uid()::text,'v1' from generate_series(1,7) i;
reset role;
insert into pickdrop_loads(id,driver_name,status,pickup_photo_path,tons)
 select gen_random_uuid(),'Fixture','pending',name,21.5 from storage.objects where name like '%1.jpg';
update pickdrop_loads set status='delivered',delivery_photo_path=(select name from storage.objects where name like '%2.jpg');
insert into pickdrop_fuel(id,driver_name,receipt_path,amount)
 select gen_random_uuid(),'Fixture',name,56.78 from storage.objects where bucket_id='fuel-receipts' and owner_id is not null;
do $$begin
 begin
  update pickdrop_loads set is_archived=true;
  raise exception 'driver archive allowed' using errcode='XX000';
 exception when raise_exception then null; end;
end$$;
set fixture.uid='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
set fixture.sid='22222222-2222-2222-2222-222222222222';
update pickdrop_loads set is_archived=true;
update pickdrop_fuel set is_archived=true;
update pickdrop_fuel set pump_photo_path=receipt_path where receipt_path like '%4.jpg';
insert into pickdrop_expenses select gen_random_uuid(),receipt_path from pickdrop_fuel where receipt_path like '%5.jpg';
delete from pickdrop_fuel where receipt_path like '%6.jpg';
update storage.objects set version='replacement' where name like '%7.jpg';
do $$begin
 assert (select count(*)=3 from pd_guard.queue(''));
 assert exists(select from storage.objects where version='v2');
 assert not exists(select from pd_guard.control where until_at is not null);
end$$;
