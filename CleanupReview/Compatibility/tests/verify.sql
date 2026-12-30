do $$begin if current_database()<>'pd_fixture' then raise exception 'Fixture only'; end if; end$$;
set fixture.uid='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
set fixture.sid='22222222-2222-2222-2222-222222222222';
create function public.fixture_call(action text, suffix text) returns text language plpgsql as $$
declare s pd_guard.slot;
begin
 select * into strict s from pd_guard.slot where path like '%'||suffix||'.jpg';
 return public.pickdrop_cleanup_v1(action,s.rid,s.kind,s.path,s.sha)->>'state';
end $$;
do $$begin
 assert fixture_call('reserve','1')='blocked';
 assert not has_function_privilege('authenticated','pd_guard.control_mode(text,text,integer)','execute');
 assert not has_function_privilege('authenticated','pd_guard.register(text,uuid,text,text)','execute');
 assert not has_table_privilege('authenticated','pd_guard.slot','UPDATE');
 assert not has_function_privilege('anon','public.pickdrop_cleanup_v1(text,uuid,text,text,text)','execute');
end$$;
select pd_guard.control_mode('arm','isolated-fixture-only',300);
do $$begin
 assert fixture_call('reserve','7')='blocked';
 assert fixture_call('reserve','4')='blocked';
end$$;
do $$begin
 assert fixture_call('reserve','1')='reserved';
 assert fixture_call('permit','1')='permitted';
 assert fixture_call('finish','1')='blocked';
end$$;
set role authenticated;
update storage.objects set version='bad' where name like '%1.jpg';
set fixture.sid='33333333-3333-3333-3333-333333333333';
delete from storage.objects where name like '%1.jpg';
reset role;
do $$begin
 assert exists(select from storage.objects where name like '%1.jpg' and version='v1');
 begin
  insert into pickdrop_expenses select gen_random_uuid(),pickup_photo_path from pickdrop_loads;
  raise exception 'fixture link accepted' using errcode='XX000';
 exception when raise_exception then null; end;
end$$;
update pickdrop_loads set driver_name='Renamed' where is_archived;
set fixture.sid='22222222-2222-2222-2222-222222222222';
set role authenticated;
delete from storage.objects where name like '%1.jpg';
reset role;
select pd_guard.control_mode('off','fixture incident shutdown');
do $$begin
 assert fixture_call('inspect','1')='absent';
 assert fixture_call('finish','1')='done';
 assert fixture_call('finish','1')='done';
 assert (select pickup_photo_path is null and pickup_photo_saved_at is not null and tons=21.5 and delivery_photo_path is not null from pickdrop_loads);
 assert fixture_call('reserve','2')='blocked';
end$$;
select pd_guard.control_mode('observe','fixture provenance only');
select pd_guard.control_mode('arm','isolated-fixture-only',300);
do $$begin
 assert fixture_call('reserve','3')='reserved';
 assert fixture_call('permit','3')='permitted';
end$$;
set role authenticated;
delete from storage.objects where name like '%3.jpg';
reset role;
do $$begin
 assert fixture_call('finish','3')='done';
 assert exists(select from pickdrop_fuel where receipt_path is null and receipt_saved_at is not null and receipt_saved_by_admin and amount=56.78);
 assert exists(select from pickdrop_fuel where pump_photo_path is not null);
end$$;
select pd_guard.control_mode('off','fixture final shutdown');
set fixture.uid='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
set fixture.sid='11111111-1111-1111-1111-111111111111';
set role authenticated;
do $$begin
 begin
   insert into storage.objects(bucket_id,name,owner_id,version) values
   ('ticket-photos','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb/pickup/10000000-0000-0000-0000-000000000001.jpg',
    'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','v2');
   raise exception 'tombstone reuse allowed' using errcode='XX000';
 exception when insufficient_privilege then null; end;
end$$;
reset role;
select 'PASS isolated policy, recovery, tombstone and historical data checks';
