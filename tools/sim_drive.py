"""Run the simulator-only controller integration sequence with the owner's verified disc."""
from pathlib import Path
import argparse
import json
import os
import subprocess
from prepare import external,run


def launch(work,udid,disc,scenario):
    sim=['xcrun','simctl']
    devices=json.loads(subprocess.check_output(sim+['list','devices','-j']))['devices']
    device=next(d for group in devices.values() for d in group if d['udid']==udid)
    if not device['name'].startswith('NFS PS2 '): raise ValueError('Use a dedicated NFS PS2 simulator')
    if device['state']=='Shutdown': run(*sim,'boot',udid)
    run(*sim,'bootstatus',udid,'-b')
    app='org.nfsrecomp.ps2'
    subprocess.run(sim+['terminate',udid,app],capture_output=True)
    run(*sim,'install',udid,work/'products/iphonesimulator/NFSPS2.app')
    data=Path(subprocess.check_output(sim+['get_app_container',udid,app,'data'],text=True).strip())
    target=data/'Documents/Owner.iso'
    if not target.exists():
        if subprocess.run(['cp','-c',disc,target],capture_output=True).returncode: run('cp',disc,target)
    print('Integration test output:',data/'Documents',flush=True)
    env=dict(os.environ,SIMCTL_CHILD_NFS_PS2_TEST_DRIVE='1',SIMCTL_CHILD_NFS_PS2_TEST_CASE=scenario)
    subprocess.run(sim+['launch',udid,app],env=env,check=True)

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=external);p.add_argument('udid');p.add_argument('disc',type=Path)
    p.add_argument('--case',choices=['race','save','reload'],default='race')
    a=p.parse_args();launch(a.work,a.udid,a.disc,a.case)
