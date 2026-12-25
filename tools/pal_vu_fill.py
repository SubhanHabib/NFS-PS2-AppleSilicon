"""Run a disc's strict Mac build and add the VU microprograms it misses.

The reference recorder only captures the microprograms it saw. A strict run can reach one it did not (Carbon CE boot,
VU1 0x0948), and the strict build then stops with "VU1 native dispatch missed". This runs hp2check with
NFS_CHECK_VU_MISS, copies the dumped program into capture/, lifts the VU code again, rebuilds and runs again, until the
run reaches the frame limit or stops for another reason. Rebuild the app (build_retail.py) afterwards.
"""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
from pal_reference import paths
from prepare import external, run

MISS = re.compile(r'strict PS2 result \d+: VU\d native dispatch missed')


def strict_run(work, boot, dest, iso, serial, frames, pad, scratch):
    shutil.rmtree(scratch, ignore_errors=True)
    scratch.mkdir(parents=True)
    env = dict(os.environ, NFS_CHECK_SERIAL=serial, NFS_CHECK_VU_MISS=str(scratch/'miss'), NFS_CHECK_CAPTURE_EVERY='500')
    args = [dest/'strict-macosx/hp2check', boot, iso, scratch/'card.ps2', str(frames)] + ([pad] if pad else [])
    with (scratch/'run.log').open('w') as log:
        subprocess.run([str(a) for a in args], cwd=scratch, env=env, stdout=log, stderr=subprocess.STDOUT)
    rows = [line for line in (scratch/'run.log').read_text(errors='replace').splitlines() if 'strict PS2 result' in line]
    return rows[-1] if rows else 'no result line'


def add_programs(dest, scratch):
    added = 0
    for unit in ('vu1', 'vu0'):
        source = scratch/'miss'/unit
        if not source.is_dir():
            continue
        target = dest/'capture'/unit
        target.mkdir(parents=True, exist_ok=True)
        for program in sorted(source.glob('*.bin')):
            if (target/program.name).exists():
                raise RuntimeError(f'{program.name} is already captured but still missed')
            shutil.copy2(program, target/program.name)
            added += 1
    return added


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('work', type=external)
    parser.add_argument('iso', type=Path)
    parser.add_argument('--frames', type=int, required=True)
    parser.add_argument('--pad', type=Path)
    parser.add_argument('--rounds', type=int, default=12)
    parser.add_argument('-j', type=int, default=3)
    a = parser.parse_args()
    record, boot, dest = paths(a.work, a.iso.resolve())
    scratch = a.work/'tmp'/(dest.name+'-strict')
    for round in range(1, a.rounds+1):
        result = strict_run(a.work, boot, dest, a.iso.resolve(), record['serial'], a.frames, a.pad, scratch)
        print(f'round {round}: {result}', flush=True)
        if not MISS.search(result):
            break
        print(f'added {add_programs(dest, scratch)} program(s)', flush=True)
        run(a.work/'retail/ref-tools/vurecomp', dest/'capture/vu1', dest/'strict-vu', '--vu0-dir', dest/'capture/vu0')
        run('cmake', '--build', dest/'strict-macosx', '--parallel', str(a.j))
    else:
        raise SystemExit('still missing programs after the last round')
