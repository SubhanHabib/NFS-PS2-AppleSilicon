"""Rebuild the private HP2 desktop comparison and capture inputs for offline translation."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
from prepare import external,run
from instrument_reference import instrument,PIN
from iop_sections import capture

HP2='a0f22e12abd99a455d3e45c6c36beae37489df67'
DIGEST='7335b8ed479481082c648958f4b5be4da65b74d042d0ab2f5237df801eafacc2'

def checkout(directory,url,pin):
    if not (directory/'.git').is_dir():
        run('git','init',directory)
        run('git','-C',directory,'fetch','--depth=1',url,pin)
        run('git','-C',directory,'checkout','--detach','FETCH_HEAD')
    if subprocess.check_output(['git','-C',directory,'rev-parse','HEAD'],text=True).strip()!=pin:
        raise ValueError(f'Unexpected upstream revision at {directory}')

def setup(work,iso):
    project=work/'upstream/hp2'
    reference=project/'.local/ps2-native-recomp'
    retail=work/'retail'
    trace=retail/'trace'
    trace.mkdir(parents=True,exist_ok=True)
    checkout(project,'https://github.com/gabegm/nfshp2-recomp.git',HP2)
    checkout(reference,'https://github.com/exoteric33/ps2-native-recomp.git',PIN)
    names='runtime-compatibility controller-input controller-menu controller-menu-input controller-disconnect retroachievements retroachievements-state'.split()
    run('python3',project/'scripts/apply-runtime-patches.py',reference,*[project/f'patches/{n}.patch' for n in names])
    instrument(reference)
    boot=retail/'boot.elf'
    if not boot.exists():
        record=json.loads(subprocess.check_output([work/'tools/probe',iso,'--boot-out',boot]))
    else: record=json.loads(subprocess.check_output([work/'tools/probe',iso]))
    import hashlib
    if record['bootSHA256']!=DIGEST or hashlib.sha256(boot.read_bytes()).hexdigest()!=DIGEST:
        raise ValueError('HP2 USA ELF hash mismatch')
    (retail/'inventory.json').write_text(json.dumps(record,indent=2)+'\n')
    build=retail/'ref-tools'
    run('cmake','-S',reference,'-B',build,'-G','Ninja','-DCMAKE_BUILD_TYPE=Release')
    run('cmake','--build',build,'--target','eerecomp','vurecomp','--parallel','4')
    run(build/'eerecomp',boot,'--out',retail/'ref-ee','--stats')
    build=retail/'mac-reference'
    run('cmake','-S',reference,'-B',build,'-G','Ninja','-DCMAKE_BUILD_TYPE=Release',
        '-DCMAKE_CXX_FLAGS_RELEASE=-O1 -DNDEBUG','-DPS2_GENERATED='+str(retail/'ref-ee'))
    run('cmake','--build',build,'--target','ps2run','--parallel','4')
    (trace/'patchpath').write_text(subprocess.check_output(['python3',project/'scripts/nointro.py',boot],text=True))

def record(work,iso):
    retail=work/'retail';trace=retail/'trace'
    for d in ['vu0','vu1','recorded-shots']: (trace/d).mkdir(exist_ok=True)
    base=[retail/'mac-reference/ps2run','--disc',iso,'--ntsc','--trace-iop','--patches',Path((trace/'patchpath').read_text().strip())]
    env=dict(os.environ,PS2_IOP_BLOCKS='0',PS2_VU_RECORD=str(trace/'vu1'),PS2_VU0_RECORD=str(trace/'vu0'))
    with (trace/'warmup.log').open('w') as log:
        subprocess.run(base+['--frames','125','--memcard',trace/'warmup.ps2'],stdout=log,stderr=log,check=True,env=dict(env,PS2_DUMP=str(trace/'warmup.ram')))
    capture(work,iso)
    drive=['--press','300:start:8']
    for n in range(600,2101,300): drive+=['--press',f'{n}:cross:9']
    drive+=['--press','2200:cross:1600','--press','2450:left:24','--press','2500:right:24','--press','2550:square:35']
    with (trace/'recorded.log').open('w') as log:
        subprocess.run(base+drive+['--frames','4000','--memcard',trace/'comparison-card.ps2','--frames-dir',trace/'recorded-shots','--frame-every','300'],
                       stdout=log,stderr=log,check=True,env=dict(env,NFS_TRACE_IOP=str(trace/'iop-pcs.bin')))
    if 'frame limit reached' not in (trace/'recorded.log').read_text():
        raise RuntimeError('The comparison stopped before its frame limit; inspect recorded.log')

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('work',type=external)
    parser.add_argument('iso',type=Path);parser.add_argument('action',choices=['setup','record'])
    a=parser.parse_args();(setup if a.action=='setup' else record)(a.work,a.iso.resolve())
