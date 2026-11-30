"""Run the simulator-only controller integration sequence with the owner's verified disc."""
from pathlib import Path
import argparse
import json
import os
import shutil
import subprocess
from prepare import external,run
from pal_revisions import REVISIONS


def launch(work,udid,disc,scenario,pad,captures,resume,relaunch,revision,renderer=None,audio_log=None):
    sim=['xcrun','simctl']
    devices=json.loads(subprocess.check_output(sim+['list','devices','-j']))['devices']
    device=next(d for group in devices.values() for d in group if d['udid']==udid)
    if not device['name'].startswith('NFS PS2 '): raise ValueError('Use a dedicated NFS PS2 simulator')
    if device['state']=='Shutdown': run(*sim,'boot',udid)
    run(*sim,'bootstatus',udid,'-b')
    app='org.nfsrecomp.ps2'
    subprocess.run(sim+['terminate',udid,app],capture_output=True)
    if not relaunch: run(*sim,'install',udid,work/'products/iphonesimulator/NFSPS2.app')
    data=Path(subprocess.check_output(sim+['get_app_container',udid,app,'data'],text=True).strip())
    name='Owner.iso' if revision=='hp2-us-v100' else revision+disc.suffix.lower()
    target=data/'Documents'/name
    if not relaunch and not target.exists():
        if subprocess.run(['cp','-c',disc,target],capture_output=True).returncode: run('cp',disc,target)
    print('Integration test output:',data/'Documents',flush=True)
    env=dict(os.environ,SIMCTL_CHILD_NFS_PS2_TEST_DRIVE='1',SIMCTL_CHILD_NFS_PS2_TEST_CASE=scenario,
             SIMCTL_CHILD_NFS_PS2_TEST_REVISION=revision,SIMCTL_CHILD_NFS_PS2_TEST_IMAGE=name)
    if pad:
        rows=[]
        for line in pad.read_text().splitlines():
            if not line.strip(): continue
            start,count,mask,axis=(int(field,0) for field in line.split())
            if not (0<=start<start+count<2**64 and 0<=mask<=0xffff and 0<=axis<=255):
                raise ValueError('Pad event outside the permitted range')
            rows.append(f'{start} {count} {mask:#x} {axis}')
        if not rows: raise ValueError('Empty pad sequence')
        (data/'Documents/buttons.pad').write_text('\n'.join(rows)+'\n')
        env['SIMCTL_CHILD_NFS_PS2_PAD_SCRIPT']='1'
    if captures:
        env['SIMCTL_CHILD_NFS_PS2_CAPTURE_FRAMES']=','.join(str(int(frame)) for frame in captures.split(','))
    if resume:
        shutil.copy2(resume,data/'Documents/input.state')
        env.update(SIMCTL_CHILD_NFS_PS2_TEST_RESUME='1',SIMCTL_CHILD_NFS_PS2_LONG_DRIVE='1')
    launch_args = ['launch']
    if renderer:
        env['SIMCTL_CHILD_PS2_GS'] = renderer
    if audio_log:
        audio_log = audio_log.resolve()
        if audio_log.exists():
            raise ValueError('Choose a new file for the audio timing log')
        env['SIMCTL_CHILD_NFS_PS2_AUDIO_TIMING'] = '1'
        launch_args.append('--stderr='+str(audio_log))
    subprocess.run(sim+launch_args+[udid,app],env=env,check=True)

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=external);p.add_argument('udid');p.add_argument('disc',type=Path)
    p.add_argument('--case',choices=['race','save','reload'],default='race')
    p.add_argument('--pad',type=Path,help='Guest-frame controller sequence from the Mac runner')
    p.add_argument('--captures',help='Comma-separated guest frames to capture in Documents')
    p.add_argument('--resume',type=Path,help='Resume an authentic private checkpoint for fault reproduction')
    p.add_argument('--relaunch-installed',action='store_true',help='Terminate and relaunch the existing installation')
    p.add_argument('--revision',choices=['hp2-us-v100',*(r[0] for r in REVISIONS.values())],default='hp2-us-v100')
    p.add_argument('--renderer',choices=['cpu','gpu'],help='Select the GS backend for a matched replay')
    p.add_argument('--audio-timing-log',type=Path,help='Write guest audio production and playback rate to a new log')
    a=p.parse_args();launch(a.work,a.udid,a.disc,a.case,a.pad,a.captures,a.resume,a.relaunch_installed,a.revision,a.renderer,a.audio_timing_log)
