"""Build the ARM64 desktop comparison and record each owner's PAL revision."""
import argparse
import json
import os
from pathlib import Path
import subprocess
from prepare import external, run
from pal_revisions import REVISIONS
from capture_pal_entries import build_comparison

SHORT = {'SLES_519.67':'ug', 'SLES_527.25':'ug2', 'SLES_535.59':'mw',
         'SLUS_214.94':'carbon', 'SLES_550.05':'prostreet', 'SLES_553.53':'undercover'}


def paths(work, iso):
    record = json.loads(subprocess.check_output([work/'tools/probe', iso]))
    if record['imageSHA256'] not in REVISIONS:
        raise ValueError('Unexpected PAL disc')
    boot = work/'revisions'/record['imageSHA256']/'boot.elf'
    return record, boot, work/'retail/pal'/SHORT[record['serial']]


def build(work, iso):
    _, boot, dest = paths(work, iso)
    dest.mkdir(parents=True, exist_ok=True)
    run(work/'retail/ref-tools/eerecomp', boot, '--out', dest/'ee', '--stats')
    run('cmake','-S',work/'upstream/hp2/.local/ps2-native-recomp','-B',dest/'build','-G','Ninja',
        '-DCMAKE_BUILD_TYPE=Release','-DCMAKE_CXX_FLAGS_RELEASE=-O1 -DNDEBUG','-DPS2_GENERATED='+str(dest/'ee'))
    run('cmake','--build',dest/'build','--target','ps2run','--parallel','4')


def pad_arguments(path):
    names='select l3 r3 start up right down left l2 r2 l1 r1 triangle circle cross square'.split()
    args=[]
    for row in path.read_text().splitlines():
        if not row.strip(): continue
        first,duration,mask,x = (int(value,0) for value in row.split())
        if not (first>=0 and duration>0 and 0<=mask<=65535 and 0<=x<=255):
            raise ValueError('Invalid private pad input: '+row)
        buttons='+'.join(name for bit,name in enumerate(names) if mask & (1<<bit))
        if buttons: args.extend(['--press',f'{first}:{buttons}:{duration}'])
        if x!=128: args.extend(['--axis',f'{first}:lx:{x}:{duration}'])
    return args


def record(work, iso, action, frames, pad=None, resume=None):
    disc, _, dest = paths(work, iso)
    driving = action in ('race-census','event-census')
    census = action == 'census' or driving
    learn = action == 'learn' or census
    trace = dest/('capture' if learn else 'trace')
    output = {'census':dest/'entry-census','race-census':dest/'race-ref','event-census':dest/'event-reference'}.get(action,trace)
    output.mkdir(exist_ok=True,parents=True)
    runner = build_comparison(work,dest) if census else dest/'build/ps2run'
    frames = frames or (5000 if driving else {'learn':1600,'record':600,'census':3500}[action])
    for name in ['shots','vu0','vu1','overlays']:
        (trace/name).mkdir(parents=True, exist_ok=True)
    (trace/'entries.txt').touch()
    shots=(output if driving else trace)/'shots'
    shots.mkdir(exist_ok=True)
    # Carbon CE is a USA (60 Hz) disc; only European serials run in PAL mode.
    cmd = [runner,'--disc',iso,'--game-dir',trace,*(['--pal'] if disc['serial'].startswith('SLES') else []),'--memcard',output/'card.ps2',
           '--frames',str(frames),'--misses',output/'misses.txt',
           '--frames-dir',shots,'--frame-every','250' if learn else '100']
    if resume: cmd.extend(['--load-state',resume.resolve()])
    if pad: cmd.extend(pad_arguments(pad))
    else:
        cmd.extend(['--press','175:start:9','--press','300:cross:8'])
        for f in [620,850,1100,1400,*range(1680,frames,140)]:
            cmd.extend(['--press',f'{f}:{"start" if f==620 else "cross"}:10'])
    env = dict(os.environ,PS2_IOP_BLOCKS='0',PS2_VU_LIVE='0',PS2_EE_LIVE=str(trace/'ee-live') if learn else '0',
               NFS_TRACE_IOP=str(trace/'iop-pcs.bin'),PS2_DUMP=str(trace/'end.ram'),
               PS2_VU_RECORD=str(trace/'vu1'),PS2_VU0_RECORD=str(trace/'vu0'))
    if census:
        entries=dest/'entry-census'
        entries.mkdir(exist_ok=True)
        env.update(PS2_EE_LIVE=str(entries/'cache'),NFS_CAPTURE_EE=str(entries))
        if driving:
            env['PS2_DUMP']=str(output/'end.ram')
        else:
            for key in ('NFS_TRACE_IOP','PS2_DUMP','PS2_VU_RECORD','PS2_VU0_RECORD'):
                env.pop(key)
    log_path=output/('run.log' if learn else 'boot.log')
    with log_path.open('w') as log:
        result=subprocess.run(cmd,cwd=output,env=env,stdout=log,stderr=log)
    # The first pass intentionally stops at the first unknown overlay.
    expected_miss = action=='record' and (trace/'end.ram').is_file() and 'missing code at 0x' in log_path.read_text()
    if not expected_miss:
        result.check_returncode()
    print('Completed',output,flush=True)


if __name__ == '__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=external)
    p.add_argument('iso',type=Path)
    p.add_argument('action',choices=['build','record','learn','census','race-census','event-census'])
    p.add_argument('--frames',type=int)
    p.add_argument('--pad',type=Path,help='Replay the same four-column input file as the strict Mac runner')
    p.add_argument('--resume',type=Path,help='Load an authentic checkpoint from this disc before replaying input')
    a=p.parse_args()
    if a.action=='build': build(a.work,a.iso.resolve())
    else: record(a.work,a.iso.resolve(),a.action,a.frames,a.pad,a.resume)
