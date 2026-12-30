"""Loopback only. Never load the application's project config or live credentials."""
from pathlib import Path
import base64, json, os, sys, subprocess, hmac, time, uuid, http.client, threading
sys.path.insert(0,str(Path(__file__).resolve().parents[2]))
run=Path.cwd()/'run'
assert os.environ['PGHOST']==str(run) and os.environ['PGDATABASE']=='pd_storage'
os.environ['PGSERVICEFILE']=str(run/'service')
def sql(q):
    return subprocess.check_output(['psql','-XAtw','-v','ON_ERROR_STOP=1','-c',q],text=True).strip()
assert sql("show data_directory")==str(run/'db') and sql("show listen_addresses")==''
def enc(s):return base64.urlsafe_b64encode(s).rstrip(b'=')
def jwt(c,s):
    claims={'role':'authenticated' if c else 'anon','exp':int(time.time())+1800}
    if c: claims.update(sub=str(uuid.UUID(c*32)),session_id=str(uuid.UUID(s*32)))
    msg=enc(b'{"alg":"HS256","typ":"JWT"}')+b'.'+enc(json.dumps(claims).encode())
    return (msg+b'.'+enc(hmac.digest((run/'secret').read_bytes().strip(),msg,'sha256'))).decode()
driver,admin,anon=jwt('b','1'),jwt('a','2'),jwt(None,None)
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
import hashlib
root=Path(__file__).resolve().parents[1]
stage=root/'payload'
stage.mkdir(exist_ok=True)
paths={}
digests={}
for kind in ['pickup','delivery','receipt']:
    img=(root/(kind+'.jpg')).read_bytes()
    paths[kind]=upload(kind)
    digests[paths[kind]]=hashlib.sha256(img).hexdigest()
req('POST','/pickdrop_loads',dict(id=str(uuid.uuid4()),driver_name='Fixture',status='delivered',
    pickup_photo_path=paths['pickup'],delivery_photo_path=paths['delivery'],pickup_ticket_number='P-134',
    delivery_ticket_number='D-134',pickup_tons=19.5,delivery_tons=19.45))
req('POST','/pickdrop_fuel',dict(id=str(uuid.uuid4()),driver_name='Fixture',receipt_path=paths['receipt'],amount=65.5))
def snapshot():
    loads=json.loads(req('GET','/pickdrop_loads?select=*',user=admin)[1])
    fuel=json.loads(req('GET','/pickdrop_fuel?select=*',user=admin)[1])
    assert len(loads)==len(fuel)==1 and not loads[0]['is_archived'] and not fuel[0]['is_archived']
    assert sql("select count(*) from storage.objects")=='3'
    for k,path in paths.items():
        data=read('fuel-receipts' if k=='receipt' else 'ticket-photos',path)
        assert hashlib.sha256(data).hexdigest()==digests[path]
        (stage/(k+'.jpg')).write_bytes(data)
    fixture=dict(loads=loads,fuel=fuel,paths=paths,digests=digests)
    (stage/'fixture.json').write_text(json.dumps(fixture))
    return fixture
before=snapshot()
print('READY one delivered load, one fuel entry, three distinct originals',digests)
for i in range(2400):
    if (root/'finish').exists():break
    time.sleep(1)
assert snapshot()==before
print('PASS isolated backend unchanged after device test')
