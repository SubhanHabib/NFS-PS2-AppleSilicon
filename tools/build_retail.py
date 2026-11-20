"""Build the owner-only HP2 static translation and optional Mac verification runner."""
import argparse
from pathlib import Path
import subprocess
from prepare import ROOT, external, run
from lift_trace import generate


def prepare(work):
    p=work/'retail'
    for required in ['trace/iop-pcs.bin','trace/iop-sections.bin','ref-ee/table.cpp']:
        if not (p/required).is_file(): raise ValueError('Missing private comparison input: '+required)
    generate(p/'trace/iop-pcs.bin',p/'strict-iop')
    run(p/'ref-tools/vurecomp',p/'trace/vu1',p/'strict-vu','--vu0-dir',p/'trace/vu0')
    patches=Path((p/'trace/patchpath').read_text().strip()).read_text().splitlines()
    values=[]
    for row in patches:
        stage,address,width,value=row.split()
        values.append('{'+f'{int(stage)},{int(width)},0x{int(address,16):x},0x{int(value,16):x}'+'},')
    (p/'intro.inc').write_text('\n'.join(values)+'\n')


def build(work,sdk,jobs,modules=None):
    p=work/'retail'
    reference=work/'upstream/hp2/.local/ps2-native-recomp'
    path=p/(('combined-' if modules else 'strict-')+sdk)
    args=['cmake','-S',ROOT/'retail','-B',path,'-G','Ninja','-DCMAKE_BUILD_TYPE=Release',
          '-DCMAKE_CXX_FLAGS_RELEASE=-O1 -DNDEBUG','-DCMAKE_OSX_ARCHITECTURES=arm64',
          '-DREFERENCE='+str(reference),'-DPRIVATE='+str(p)]
    if modules: args.append('-DNFS_PAL_MODULES='+';'.join(modules))
    if sdk!='macosx':
        sysroot=subprocess.check_output(['xcrun','--sdk',sdk,'--show-sdk-path'],text=True).strip()
        args+=['-DCMAKE_SYSTEM_NAME=iOS','-DCMAKE_OSX_SYSROOT='+sysroot,'-DCMAKE_OSX_DEPLOYMENT_TARGET=16.0']
    else: args+=['-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0']
    run(*args)
    run('cmake','--build',path,'--parallel',str(jobs))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work',type=external)
    parser.add_argument('sdk',choices=['prepare','macosx','iphoneos','iphonesimulator'])
    parser.add_argument('-j',type=int,default=4)
    parser.add_argument('--pal',action='store_true',help='Link all three prepared PAL modules with the HP2 runtime')
    args=parser.parse_args()
    if args.sdk=='prepare': prepare(args.work)
    else: build(args.work,args.sdk,args.j,['ug','ug2','mw'] if args.pal else None)
