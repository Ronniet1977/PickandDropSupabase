"""Build only from local source. No app SupabaseConfig, Keychain or real Photos library."""
from pathlib import Path
import subprocess as sp
base=Path(__file__).resolve().parents[4]
src=base/'PickandDrop'
work=Path.cwd()/'run'
def read(name):return (src/(name+'.swift')).read_text()
def part(s,a,b):return s[s.index(a):s.index(b,s.index(a))]
a=read('SupabaseRESTManager')
f=read('FuelSupabaseManager')
body=part(a,'import Foundation','final class CompanySupabaseManager')
body+=part(a,'final class LoadSupabaseManager','    func fetchLoadsForPhotoExport')+a[a.index('    func archiveVerifiedLoad'):]
body+=part(f,'final class FuelSupabaseManager','    func fetchFuelForPhotoExport')+f[f.index('    func archiveVerifiedFuel'):]
body+=part(read('Models'),'struct SupabaseLoad:','struct DriverSummary:')
body+=part(read('SupabaseAuthManager'),'enum SupabaseAuthError','final class AppUpdateManager')
for name in ['FuelReceiptStorageManager','TicketPhotoStorageManager']:
    t=read(name)
    body+=part(t,'@MainActor','    func upload')+t[t.index('    func download'):]
body+=read('CloseWeekService')
# Direct loopback endpoints in place of Kong. Keep client request/response semantics.
body=body.replace(r'\(SupabaseConfig.projectURL)/rest/v1','http://127.0.0.1:58650').replace(r'\(SupabaseConfig.projectURL)/storage/v1','http://127.0.0.1:58648')
body=part(body,'import Foundation','            let root = try FileManager')+'            let root = fixtureRoot\n'+body[body.index('            let project = WeeklyPicture'):]
# Terminate after the request has completed but before the finish RPC.
body=body.replace('        // A 2xx is not proof.', '''        if CommandLine.arguments.last=="interrupt" { exit(77) }
        // A 2xx is not proof.''')
assert 'https://' not in body
(work/'Client.swift').write_text(body)
sp.run(['xcrun','swiftc','-module-cache-path',str(work/'swiftcache'),'-default-isolation','MainActor','-parse-as-library',
        str(src/'WeeklyPhotoCleanup.swift'),str(src/'PhotoPathFilter.swift'),str(work/'Client.swift'),
        str(Path(__file__).parent/'Adapter.swift'),'-o',str(work/'client')],check=True)
