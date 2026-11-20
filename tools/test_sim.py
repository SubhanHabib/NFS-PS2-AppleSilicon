"""Build the simulator tests once, then run each on a dedicated simulator."""
import argparse
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import time
from prepare import external, run


def test(work, target, iso=None, long_drive=False, two_discs=False,pal=None,installed=False):
    project = work/'project'
    derived = project/'DerivedData'
    products = derived/'Build/Products'
    if target == 'build':
        run('xcodebuild','-quiet','-project',project/'NFSPS2.xcodeproj','-scheme','Mobile','-configuration','Release',
            '-destination','generic/platform=iOS Simulator','-derivedDataPath',derived,'ARCHS=arm64','build-for-testing')
        return
    udid = target
    app = 'org.nfsrecomp.ps2'
    sim = ['xcrun','simctl']
    devices = json.loads(subprocess.check_output(sim+['list','devices','-j']))['devices']
    device = next(d for group in devices.values() for d in group if d['udid']==udid)
    if not device['name'].startswith('NFS PS2 '):
        raise ValueError('Choose a dedicated simulator named NFS PS2 … for a fresh-install test')
    if device['state']=='Shutdown': run(*sim,'boot',udid)
    run(*sim,'bootstatus',udid,'-b')
    existing = subprocess.run(sim+['get_app_container',udid,app],capture_output=True).returncode == 0
    if installed and not existing: raise ValueError('The four-disc installation is missing')
    if existing and not installed:
        run(*sim,'uninstall',udid,app)
    run(*sim,'install',udid,products/'Release-iphonesimulator/NFSPS2.app')
    if not installed:
        groups=Path.home()/'Library/Developer/CoreSimulator/Devices'/udid/'data/Containers/Shared/AppGroup'
        local=next(meta.parent/'File Provider Storage' for meta in groups.glob('*/.com.apple.mobile_container_manager.metadata.plist')
                   if plistlib.loads(meta.read_bytes()).get('MCMMetadataIdentifier')=='group.com.apple.FileProvider.LocalStorage')
        local.mkdir(exist_ok=True)
        shutil.copy2(work/'fixture/PS2SDK.iso',local/'PS2SDK.iso')
        container = Path(subprocess.check_output(sim+['get_app_container',udid,app,'data'],text=True).strip())
        shutil.copy2(work/'fixture/PS2SDK.iso',container/'Documents/PS2SDK.iso')
        if pal:
            for i,disc in enumerate(pal):
                for dest in [container/'Documents'/f'PAL{i+1}.cso',local/f'PAL{i+1}.cso']:
                    dest.unlink(missing_ok=True)
                    subprocess.run(['cp','-c',disc,dest],check=True)
        if iso:
            for target in [container/'Documents/Owner.iso', local/'Owner.iso']:
                if target.exists() and target.stat().st_size==iso.stat().st_size and target.stat().st_mtime==iso.stat().st_mtime: continue
                if subprocess.run(['cp','-c','-p',iso,target],capture_output=True).returncode: shutil.copy2(iso,target)
    results = work/'validation'
    results.mkdir(exist_ok=True)
    evidence = results/(udid+'-'+str(time.time_ns())+'.xcresult')
    configs = sorted(products.glob('Mobile_*.xctestrun'),key=lambda p:p.stat().st_mtime)
    if not configs: raise ValueError('First run test_sim.py with build')
    if installed: method='testFourInstalledRetailDiscs'
    elif pal: method='testFourRetailDiscs' if iso else 'testPALDiscPreviews'
    elif two_discs: method='testTwoDiscLibrary'
    elif long_drive: method='testExtendedRetailDrive'
    else: method='testRetailFilesAndDrive' if iso else 'testImportAndReload'
    run('xcodebuild','-xctestrun',configs[-1],'-destination','id='+udid,
        '-parallel-testing-enabled','NO','-resultBundlePath',evidence,
        '-only-testing:PickerTests/PickerTests/'+method,'test-without-building')
    print(evidence)


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=external)
    p.add_argument('target',help='build or simulator UDID')
    p.add_argument('--iso',type=Path,help='Select the retail Files and driving test instead of the diagnostic')
    p.add_argument('--pal',nargs=3,type=Path,metavar=('UG','UG2','MW'),help='Test importing and booting three compact PAL discs')
    mode=p.add_mutually_exclusive_group()
    mode.add_argument('--installed',action='store_true',help='Update an existing simulator installation and boot all four retained discs')
    mode.add_argument('--long-drive',action='store_true',help='Drive until the on-screen result is recognized. Inspect the captured placing.')
    mode.add_argument('--two-discs',action='store_true',help='Import the diagnostic and the retail ISO, then relaunch the saved diagnostic')
    args=p.parse_args()
    if (args.long_drive or args.two_discs) and not args.iso: p.error('Select a retail ISO with --iso')
    if args.installed and (args.iso or args.pal): p.error('--installed uses the existing disc copies')
    test(args.work,args.target,args.iso,args.long_drive,args.two_discs,args.pal,args.installed)
