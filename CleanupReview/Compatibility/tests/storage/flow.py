"""Loopback only. Never load the application's project config or live credentials."""
from pathlib import Path
import base64, json, os, sys, subprocess, hmac, time, uuid, http.client, threading
sys.path.insert(0,str(Path(__file__).resolve().parents[2]))
import registrar
run=Path.cwd()/'run'
assert os.environ['PGHOST']==str(run) and os.environ['PGDATABASE']=='pd_storage'
os.environ['PGSERVICEFILE']=str(run/'service')
def sql(q):
    return subprocess.check_output(['psql','-XAtw','-v','ON_ERROR_STOP=1','-c',q],text=True).strip()
assert sql("show data_directory")==str(run/'db') and sql("show listen_addresses")==''
assert registrar.db("select current_user")=='pd_registrar'
def enc(s):return base64.urlsafe_b64encode(s).rstrip(b'=')
def jwt(c,s):
    claims={'role':'authenticated' if c else 'anon','exp':int(time.time())+1800}
    if c: claims.update(sub=str(uuid.UUID(c*32)),session_id=str(uuid.UUID(s*32)))
    msg=enc(b'{"alg":"HS256","typ":"JWT"}')+b'.'+enc(json.dumps(claims).encode())
    return (msg+b'.'+enc(hmac.digest((run/'secret').read_bytes().strip(),msg,'sha256'))).decode()
driver,admin,anon=jwt('b','1'),jwt('a','2'),jwt(None,None)
img=(run/'fixture.jpg').read_bytes()
def req(method,path,data=None,user=driver,allow=False):
    storage=path.startswith('/object/')
    headers={'Authorization':'Bearer '+user}
    if storage and method in ('PUT','POST'):
        headers.update({'Content-Type':'image/jpeg','x-upsert':'true' if method=='PUT' else 'false'})
    elif data is not None:
        headers['Content-Type']='application/json'
        data=json.dumps(data).encode()
    h=http.client.HTTPConnection('127.0.0.1',58648 if storage else 58650,timeout=10)
    h.request(method,path,data,headers)
    resp=h.getresponse()
    content=resp.read()
    h.close()
    if not allow and not 200<=resp.status<300:raise RuntimeError((method,path,resp.status,content[:260]))
    return resp.status,content
def upload(kind):
    bucket='fuel-receipts' if kind=='receipt' else 'ticket-photos'
    p=str(uuid.UUID('b'*32))+'/'+('' if kind=='receipt' else kind+'/')+str(uuid.uuid4())+'.jpg'
    req('POST','/object/'+bucket+'/'+p,img)
    return p
def read(b,p):
    return req('GET','/object/authenticated/'+b+'/'+p,user=admin)[1]
def app(mode):
    proc=subprocess.run([str(run/'client'),mode],env={'FIXTURE_TOKEN':admin,'HOME':str(run),'PATH':os.environ['PATH']},
                        capture_output=True,text=True,timeout=95)
    print(mode,proc.returncode,proc.stdout[-550:],proc.stderr[-160:])
    assert proc.returncode==(77 if mode=='interrupt' else 0)
    return proc.stdout
def row(**kw):return dict(id=str(uuid.uuid4()),driver_name='Fixture',**kw)
def arm():sql("select pd_guard.control_mode('arm','local integration only',600)")
def scenario():
    legacy='Fixture_132/'+str(uuid.uuid4()).upper()+'.jpg'
    for i in range(2):
        result=req('PUT','/object/fuel-receipts/'+legacy,img,anon,True)
        assert result[0]==200
        print('PASS legacy PUT',result[0])
    assert req('GET','/object/fuel-receipts/'+legacy,user=anon,allow=True)[1]==img
    print("PASS legacy read")
    pickup=upload('pickup')
    delivery=upload('delivery')
    receipt=upload('receipt')
    load=row(status='pending',pickup_photo_path=pickup,pickup_tons=19.5,rate_per_ton=7.5,pickup_ticket_number='1234')
    req('POST','/pickdrop_loads',load)
    assert sql("select count(*) from pd_guard.queue('')")=='0'
    req('PATCH','/pickdrop_loads?id=eq.'+load['id'],dict(status='delivered',delivery_photo_path=delivery))
    req('POST','/pickdrop_fuel',row(amount=65.5,receipt_path=receipt))
    assert registrar.sweep(read)==(3,0)
    print('PASS registrar verified all three before archive')
    assert req('PUT','/object/ticket-photos/'+pickup,img+b'X',driver,True)[0]>=400
    assert read('ticket-photos',pickup)==img
    print('PASS attempted replacement blocked')
    assert sql("select count(*) from pd_guard.slot where state='ready'")=='3'
    arm()
    code,body=req('DELETE','/object/ticket-photos',{'prefixes':[pickup]},admin,True)
    assert read('ticket-photos',pickup)==img
    print('PASS prearchive deletion refused or empty',code,body[:70])
    assert 'interrupted' in app('deny')
    assert sql('select count(*) from pickdrop_loads where is_archived')=='0'
    assert sql("select count(*) from pd_guard.slot where state='ready'")=='3'
    result=app('close')
    assert 'Cloud deletions confirmed: 3' in result and 'Pending cleanup: 0' in result
    assert sql("select count(*) from pd_guard.slot where state='done'")=='3'
    assert sql("select count(*) from pickdrop_loads where pickup_tons=19.5 and rate_per_ton=7.5 and pickup_ticket_number='1234' and is_archived and pickup_photo_saved_at is not null and delivery_photo_saved_at is not null and pickup_photo_path is null and delivery_photo_path is null")=='1'
    assert sql("select count(*) from pickdrop_fuel where amount=65.5 and is_archived and receipt_saved_at is not null and receipt_saved_by_admin and receipt_path is null")=='1'
    for p in (pickup,delivery,receipt):
        b='fuel-receipts' if p==receipt else 'ticket-photos'
        assert req('GET','/object/authenticated/'+b+'/'+p,user=admin,allow=True)[0] in (400,404)
    print('PASS one Close Week removes three verified objects, preserves amounts and timestamps')
    path=upload('receipt')
    req('POST','/pickdrop_fuel',row(amount=54,receipt_path=path))
    def catch_up():
        time.sleep(1)
        assert registrar.sweep(read)==(1,0)
    worker=threading.Thread(target=catch_up)
    worker.start()
    app('interrupt')
    worker.join()
    assert sql("select count(*) from pd_guard.slot where state='issued'")=='1'
    assert sql("select count(*) from storage.objects where name='"+path+"'")=='0'
    req('POST','/pickdrop_loads',row(status='delivered',pickup_ticket_number='NEW'))
    req('POST','/pickdrop_fuel',row(amount=999))
    result=app('recover')
    assert 'Earlier deletions reconciled: 1' in result and 'Pending cleanup: 0' in result
    assert sql('select count(*) from pickdrop_fuel where is_archived=false and amount=999')=='1'
    assert sql("select count(*) from pickdrop_loads where is_archived=false and pickup_ticket_number='NEW'")=='1'
    assert sql("select count(*) from pd_guard.slot where state='done'")=='4'
    assert read('fuel-receipts',legacy)==img
    files=[f for f in (run/'blob').rglob('*') if f.is_file()]
    assert len(files)==1 and files[0].parent.name==legacy.split('/')[1]
    print('PASS only legacy bytes remain in local Storage backend')
    print('PASS delayed registrar, post-delete interruption and archived-only recovery')
try:scenario()
finally:sql("select pd_guard.control_mode('off','fixture always disarm')")
