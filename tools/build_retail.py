"""Build the owner-only HP2 static translation and optional Mac verification runner."""
import argparse
import os
from pathlib import Path
import subprocess
from prepare import ROOT, external, run
from lift_trace import generate
from metal_gs import fetch
from eefast import eefast_args
from pal_revisions import LINKED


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


def build(work,sdk,jobs,modules=None,metal=True):
    p=work/'retail'
    reference=work/'upstream/hp2/.local/ps2-native-recomp'
    path=p/(('combined-' if modules else 'strict-')+sdk)
    args=['cmake','-S',ROOT/'retail','-B',path,'-G','Ninja','-DCMAKE_BUILD_TYPE=Release',
          '-DCMAKE_CXX_FLAGS_RELEASE='+os.environ.get('NFS_PS2_OPT','-O1')+' -DNDEBUG','-DCMAKE_OSX_ARCHITECTURES=arm64',
          '-DREFERENCE='+str(reference),'-DPRIVATE='+str(p)]
    args.append('-DNFS_WGPU='+(str(fetch(work,sdk)) if metal else ''))
    if modules:
        args.append('-DNFS_PAL_MODULES='+';'.join(modules))
        # The combined runtime is the one that ships: EEFAST ON when the profile files are there, else OFF with a loud warning.
        eefast,note=eefast_args(work)
        args+=eefast
        print(note,flush=True)
    # NFS_PCSX2=<PCSX2 v2.8.2 tree> builds PCSX2's GS renderer in too (PS2_GS=pcsx2); empty turns it off. Unset keeps the build's choice.
    if 'NFS_PCSX2' in os.environ: args.append('-DNFS_PCSX2='+os.environ['NFS_PCSX2'])
    if sdk!='macosx':
        sysroot=subprocess.check_output(['xcrun','--sdk',sdk,'--show-sdk-path'],text=True).strip()
        tv=sdk.startswith('appletv')  # Apple TV: same arm64 runtime, tvOS 27.1 sysroot (MetalFX needs 27.1)
        args+=['-DCMAKE_SYSTEM_NAME='+('tvOS' if tv else 'iOS'),'-DCMAKE_OSX_SYSROOT='+sysroot,'-DCMAKE_OSX_DEPLOYMENT_TARGET='+('27.1' if tv else '16.0')]
    else: args+=['-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0']
    run(*args)
    run('cmake','--build',path,'--parallel',str(jobs))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work',type=external)
    parser.add_argument('sdk',choices=['prepare','macosx','iphoneos','iphonesimulator','appletvos','appletvsimulator'])
    parser.add_argument('-j',type=int,default=4)
    parser.add_argument('--metal-gs',action=argparse.BooleanOptionalAction,default=True,help='Build the Metal GS rasterizer (default); disable for a software-only reference build')
    parser.add_argument('--pal',action='store_true',help='Link the prepared PAL modules (LINKED) with the HP2 runtime')
    args=parser.parse_args()
    if args.sdk=='prepare': prepare(args.work)
    else: build(args.work,args.sdk,args.j,list(LINKED) if args.pal else None,args.metal_gs)
