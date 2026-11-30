"""Stage the private device IPA, Mac app, fixture ISO and measured package inventory."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import zipfile
from prepare import external
from pal_revisions import REVISIONS, TAGS, catalog as pal_catalog

def digest(p):
    sha=hashlib.sha256()
    with p.open('rb') as f:
        for block in iter(lambda:f.read(1<<20),b''): sha.update(block)
    return sha.hexdigest()

def ee_build(exe):
    """'on' when the player has the EEFAST start-up line (retail/eefast/EEFastSay.inc), 'off' when it has the plain-build
    warning (EEFastWarn.inc), 'unknown' when it has neither (a runtime from before the warning existed, built without EEFAST)."""
    data=Path(exe).read_bytes()
    if b'PS2_EE fast build (EEFAST=ON)' in data: return 'on'
    return 'off' if b'PS2_EE plain build (EEFAST=OFF)' in data else 'unknown'

def package(work,out,allow_plain_ee=False):
    products=work/'products'
    images=[work/'baseline-products/NFS-PS2-unsigned.ipa',work/'validation/fixture-only.ipa',products/'NFS-PS2-unsigned.ipa']
    sizes=[p.stat().st_size for p in images]
    ipa=images[-1]
    with zipfile.ZipFile(ipa) as z,tempfile.TemporaryDirectory() as temp:
        prefix='Payload/NFSPS2.app/'
        names=z.namelist()
        if any(not s.startswith(prefix) or '_CodeSignature' in s for s in names): raise ValueError('Unexpected payload')
        if any(Path(n).suffix.lower() in ['.iso','.cso','.chd','.img','.bin','.elf','.irx','.bios','.cpp','.ps2','.pcm','.wav'] for n in names):
            raise ValueError('Private build input found in IPA')
        plist=plistlib.loads(z.read(prefix+'Info.plist'))
        if plist['UIDeviceFamily']!=[1,2] or plist['CFBundleIdentifier']!='org.nfsrecomp.ps2': raise ValueError('Unexpected device target')
        catalog=json.loads(z.read(prefix+'catalog.json'))
        linked = {r['id'] for r in catalog if not r.get('importOnly')}
        mods = tuple(TAGS[h] for h,revis in REVISIONS.items() if revis[0] in linked)
        if linked != {'hp2-us-v100','sdk-fixture',*(REVISIONS[h][0] for h in REVISIONS if TAGS[h] in mods)}:
            raise ValueError('Unexpected linked modules')
        if [r for r in catalog if r['id'] not in ('sdk-fixture','hp2-us-v100')] != pal_catalog(work,mods):
            raise ValueError('Unexpected PAL revisions')
        exe=Path(z.extract(prefix+'NFSPS2',temp))
        magic=subprocess.check_output(['file',exe],text=True)
        if 'arm64' not in magic or subprocess.run(['codesign','-d',exe],capture_output=True).returncode==0:
            raise ValueError('Expected unsigned ARM64 binary')
        imports=subprocess.check_output(['nm','-u',exe],text=True)
        forbidden=['_dlopen','_mprotect','_posix_spawn','_system','_execve','_pthread_jit_write_protect_np']
        if any(line.split()[-1] in forbidden for line in imports.splitlines() if line.strip()):
            raise ValueError('Unexpected compiler or execution primitive in player')
        included=[n[len(prefix):] for n in names]
        ipa_ee=ee_build(exe)
    app=products/'macosx/NFSPS2.app'
    mac_ee=ee_build(app/'Contents/MacOS/NFSPS2')
    # A Build with the game modules must have EEFAST (about 15% less main CPU time); a plain one only on purpose.
    if mods and (ipa_ee!='on' or mac_ee!='on'):
        print('*'*100+f'\n*** WARNING: EEFAST IS OFF in this build (iPad/iPhone app: {ipa_ee}, Mac app: {mac_ee}).'
              '\n*** The main CPU (EE) runs about 15% slower. Build the runtime with tools/build_retail.py or tools/eefast.py.\n'+'*'*100,flush=True)
        if not allow_plain_ee: raise SystemExit('package.py: not packaging a Build without EEFAST (use --allow-plain-ee on purpose)')
    out.mkdir(parents=True,exist_ok=True)
    target=out/'NFS-PS2-development-unsigned.ipa'
    shutil.copy2(ipa,target)
    subprocess.run(['codesign','--verify','--strict',app],check=True)
    if subprocess.check_output(['lipo','-archs',app/'Contents/MacOS/NFSPS2'],text=True).strip()!='arm64':
        raise ValueError('Mac app must be ARM64')
    dest=out/'NFSPS2.app'
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        stage=Path(tmp)/app.name
        subprocess.run(['ditto',app,stage],check=True)
        if dest.exists(): dest.rename(Path(tmp)/'old.app')
        stage.rename(dest)
    shutil.copy2(work/'fixture/PS2SDK.iso',out/'PS2SDK.iso')
    record=json.loads((work/'retail/inventory.json').read_text())
    info={'ipa':target.name,'build':plist['CFBundleVersion'],'sha256':digest(target),'compressedBytes':sizes[-1],'sharedLauncherBytes':sizes[0],
          'diagnosticIncrementBytes':sizes[1]-sizes[0],'hp2IncrementBytes':sizes[2]-sizes[1],
          'hp2ImportedImageBytes':record['bytes'],'fixtureImportedImageBytes':(out/'PS2SDK.iso').stat().st_size,
          'filesInIPA':included,'catalog':catalog,'macExecutableSHA256':digest(dest/'Contents/MacOS/NFSPS2'),
          'eefast':{'ipa':ipa_ee,'mac':mac_ee}}
    if mods:
        measurements=work/'validation/pal-sizes'
        cumulative = [sizes[1],(measurements/'hp2.ipa').stat().st_size,
                      *((measurements/('+'.join(mods[:i])+'.ipa')).stat().st_size for i in range(1,len(mods))),sizes[-1]]
        info['hp2IncrementBytes']=cumulative[1]-cumulative[0]
        info['palIncrementBytes']={tag:cumulative[i+2]-cumulative[i+1] for i,tag in enumerate(mods)}
        info['palDiscBytes']={REVISIONS[h][0]:json.loads((work/'revisions'/h/'inventory.json').read_text())['bytes']
                              for h in REVISIONS if TAGS[h] in mods}
    (out/'Build manifest.json').write_text(json.dumps(info,indent=2)+'\n')
    print(json.dumps({k:v for k,v in info.items() if not isinstance(v,list)},indent=2))

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('work',type=external);parser.add_argument('output',type=external)
    parser.add_argument('--allow-plain-ee',action='store_true',help='Package a Build whose runtime has EEFAST=OFF (on purpose only)')
    a=parser.parse_args();package(a.work,a.output,a.allow_plain_ee)
