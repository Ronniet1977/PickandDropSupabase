"""Private photo registrar. Run once or continuously with --watch. Python 3.11+, psql. No upload, DELETE or gate permission."""
import hashlib
import json
import os
import re
import ssl
import subprocess
import sys
import time
import urllib.request
from urllib.parse import urlsplit

UUID = r'[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}'
KEY = re.compile(fr'({UUID})/(?:(pickup|delivery)/)?{UUID}\.jpg')
LIMIT = 25 * 1024 * 1024

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        raise ValueError('redirect blocked')

def db(query):
    # Connection is fixed by an operator-owned service file. No ambient PGHOST.
    env = {k: os.environ[k] for k in ('PATH','HOME','PGSERVICEFILE','PGPASSFILE') if k in os.environ}
    env.update(PGSERVICE='pd_registrar', PGCONNECT_TIMEOUT='8')
    result = subprocess.run(['psql','-X','-w','-qAt','-v','ON_ERROR_STOP=1','-c',query],
                            env=env, text=True, capture_output=True, timeout=40, check=True)
    return result.stdout.strip()

def fetch(bucket, path):
    origin = os.environ['PD_STORAGE_ORIGIN']
    url = urlsplit(origin)
    if not (url.scheme=='https' and url.hostname and origin=='https://'+url.hostname
            and re.fullmatch('[a-z0-9-]+[.]supabase[.]co',url.hostname)):
        raise ValueError('invalid project origin')
    client = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect(),
                    urllib.request.HTTPSHandler(context=ssl.create_default_context()))
    req = urllib.request.Request(origin+'/storage/v1/object/authenticated/'+bucket+'/'+path,
        headers={'Authorization':'Bearer '+os.environ['PD_READER_JWT'],
                 'apikey':os.environ['PD_PUBLIC_KEY'],'Cache-Control':'no-cache','Accept-Encoding':'identity'})
    with client.open(req,timeout=25) as response:
        if response.status!=200 or response.headers.get_content_type()!='image/jpeg' or response.headers.get('Content-Range'):
            raise ValueError('unexpected image response')
        data = response.read(LIMIT+1)
        if int(response.headers.get('Content-Length',len(data)))!=len(data):
            raise ValueError('short read')
        return data

def sweep(reader=fetch):
    after = ''
    registered = failed = 0
    while True:
        rows = db("select row_to_json(q) from pd_guard.queue('"+after+"') q").splitlines()
        if not rows:
            return registered, failed
        for line in rows:
            row = json.loads(line)
            path, bucket, oid, version = (row[k] for k in ('path','bucket','object_id','generation'))
            m = KEY.fullmatch(path)
            if not m or path==after or bucket!=('ticket-photos' if m[2] else 'fuel-receipts'):
                raise ValueError('invalid candidate')
            after = path
            try:
                if not re.fullmatch(UUID,oid) or not re.fullmatch('[A-Za-z0-9._:-]{1,160}',version):
                    raise ValueError('unsupported generation')
                data = reader(bucket,path)
                if len(data)>LIMIT or not data.startswith(b'\xff\xd8\xff') or not data.endswith(b'\xff\xd9'):
                    raise ValueError('invalid JPEG envelope')
                digest = hashlib.sha256(data).hexdigest()
                # Every interpolated value is fully allowlisted. Database rechecks
                # captured owner, link, generation and exclusive references under lock.
                if db(f"select pd_guard.register('{path}','{oid}','{version}','{digest}')")!='t':
                    raise ValueError('stale candidate')
                registered += 1
            except Exception as error:
                failed += 1
                print('held',oid,type(error).__name__,file=sys.stderr)
        if len(rows)<50:
            return registered,failed

if __name__=='__main__':
    if sys.argv[1:] not in ([], ['--watch']):
        sys.exit('usage: registrar.py [--watch]')
    try:
        while True:
            ok,held=sweep()
            if ok or held or len(sys.argv)==1:
                print('registered',ok,'held',held,flush=True)
            if len(sys.argv)==1:
                sys.exit(int(held>0))
            time.sleep(2 if not held else 5)
    except Exception as error:
        print('sweep aborted',type(error).__name__,file=sys.stderr)
        sys.exit(2)
