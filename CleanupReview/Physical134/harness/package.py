from pathlib import Path
import plistlib,shutil,subprocess,os
team=os.environ["ACCEPT_TEAM"]
identity=os.environ["ACCEPT_IDENTITY"]
prefix=os.environ["ACCEPT_PREFIX"]
for profile in (Path.home()/'Library/Developer/Xcode/UserData/Provisioning Profiles').glob('*.mobileprovision'):
    b=profile.read_bytes()
    if b'<?xml' not in b:continue
    a=plistlib.loads(b[b.index(b'<?xml'):b.index(b'</plist>')+8])
    if a['Entitlements'].get('application-identifier')==team+'.*' and a['Entitlements'].get('get-task-allow'):break
else:raise RuntimeError('No development profile')
for mode in ('deny','save'):
    name='PD134'+mode.capitalize()
    app=Path(name+'.app')
    app.mkdir(exist_ok=True)
    bundle=prefix+'.'+mode
    for p in Path('payload').iterdir():shutil.copy(p,app/p.name)
    shutil.copy('Acceptance',app/'Acceptance')
    shutil.copy(profile,app/'embedded.mobileprovision')
    info=dict(CFBundleName=name,CFBundleDisplayName='PD134 '+mode.capitalize(),CFBundleIdentifier=bundle,CFBundleExecutable='Acceptance',
              CFBundlePackageType='APPL',CFBundleInfoDictionaryVersion='6.0',CFBundleShortVersionString='1.0',
              CFBundleVersion='134',MinimumOSVersion='26.0',LSRequiresIPhoneOS=True,UIDeviceFamily=[1],
              CFBundleSupportedPlatforms=['iPhoneOS'],UILaunchScreen={},UISupportedInterfaceOrientations=['UIInterfaceOrientationPortrait'],
              NSPhotoLibraryUsageDescription=('Choose Don’t Allow to verify denied access. No photos will be saved.' if mode=='deny'
              else 'Allow Full Access to save three synthetic images and verify their original bytes and album placement.'),
              NSPhotoLibraryAddUsageDescription='Save three synthetic staging pictures for the Build 134 acceptance test.')
    (app/'Info.plist').write_bytes(plistlib.dumps(info))
    ent={'application-identifier':team+'.'+bundle,'com.apple.developer.team-identifier':team,'get-task-allow':True}
    Path(mode+'.plist').write_bytes(plistlib.dumps(ent))
    subprocess.run(['codesign','--force','--sign',identity,'--entitlements',mode+'.plist','--generate-entitlement-der',str(app)],check=True)
    subprocess.run(['codesign','--verify','--strict',str(app)],check=True)
