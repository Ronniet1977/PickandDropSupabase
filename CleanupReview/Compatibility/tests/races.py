"""Separate psql sessions synchronized by stdout, not timing sleeps."""
import subprocess,os
assert os.environ['PGDATABASE']=='pd_fixture' and os.environ['PGHOST'].startswith('/private/tmp/pdtest.')
cmd=['psql','-X','-qAt','-w','-v','ON_ERROR_STOP=1']
auth="""set fixture.uid='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
set fixture.sid='22222222-2222-2222-2222-222222222222';"""
def call(sql):
    return subprocess.check_output(cmd+['-c',auth+sql],text=True,timeout=10).strip()
def race(first,second,expected):
    a=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
    a.stdin.write(auth+"begin;"+first+";select 'LOCKED';\n")
    a.stdin.flush()
    while True:
        line=a.stdout.readline()
        assert line
        if line.strip()=='LOCKED':break
    b=subprocess.Popen(cmd+['-c',auth+"set application_name='fixture_waiter';"+second],stdout=subprocess.PIPE,text=True)
    try:
        for i in range(60):
            if call("select count(*) from pg_stat_activity where application_name='fixture_waiter' and wait_event_type='Lock'")=='1':break
        else: raise RuntimeError("waiter did not block")
    finally:
        a.communicate("commit;\n",timeout=8)
    out=b.communicate(timeout=10)[0].strip()
    assert a.returncode==b.returncode==0 and out==expected,(out,expected)
assert call("select current_database()")=="pd_fixture"
call("select pd_guard.control_mode('observe','race fixture approval');select pd_guard.control_mode('arm','race fixture approval',240)")
# An outstanding authorization must not survive a disarm and re-arm.
assert call("select fixture_call('reserve','2')")=='reserved'
race("select pd_guard.control_mode('off','race emergency shutdown')",
     "select fixture_call('permit','2')","blocked")
call("select pd_guard.control_mode('observe','race fixture approval');select pd_guard.control_mode('arm','race fixture approval',240)")
assert call("select fixture_call('permit','2')")=='blocked'
print("PASS disarm wins against concurrent permit and invalidates earlier reservation")
# One admin reserves. Concurrent re-link invalidates the slot before dispatch.
assert call("select fixture_call('reserve','2')")=='reserved'
race("insert into pickdrop_expenses select gen_random_uuid(),delivery_photo_path from pickdrop_loads",
     "select fixture_call('permit','2')","blocked")
assert call("select state from pd_guard.slot where path like '%2.jpg'")=='hold'
print("PASS shared link wins against concurrent permit")
call("select pd_guard.control_mode('off','race fixture shutdown')")
