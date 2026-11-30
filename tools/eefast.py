"""EEFAST for release runtimes: ON when the profile files are there, else OFF with a loud warning.

EEFAST (retail/eefast/EEFast.cmake) builds the main CPU (EE) tables with -Os, a profile (PGO) and -Oz for the
seldom-run files: about 15% less EE time, same pictures. It needs two private files made from the profile runs:
WORK/retail/pgo/ee.profdata and WORK/retail/pgo/cold-99.txt.

  NFS_PS2_EEFAST       unset or "auto": ON if both files are there, else OFF with a warning (default)
                       "1"/"on": ON, and stop if a file is missing.  "0"/"off": OFF on purpose (still warns).
  NFS_PS2_EEFAST_PGO   another folder with the two files (tests).

tools/build_retail.py uses this for the combined runtime. Run alone, it sets EEFAST on existing build folders
(configure only; build them afterwards):  python3 tools/eefast.py WORK BUILD_DIR [BUILD_DIR ...]
"""
import os
from pathlib import Path
import subprocess
import sys

FILES = ('ee.profdata', 'cold-99.txt')


def banner(lines):
    bar = '*' * 100
    return '\n'.join([bar, *('*** ' + line for line in lines), bar])


def eefast_args(work):
    """CMake arguments for EEFAST and one line to print (a loud banner when EEFAST ends up OFF)."""
    pgo = Path(os.environ.get('NFS_PS2_EEFAST_PGO') or Path(work) / 'retail/pgo')
    mode = os.environ.get('NFS_PS2_EEFAST', 'auto').strip().lower()
    missing = [name for name in FILES if not (pgo / name).is_file()]
    if mode in ('0', 'off', 'no', 'false'):
        reason = 'turned off on purpose (NFS_PS2_EEFAST=' + os.environ['NFS_PS2_EEFAST'] + ')'
    elif missing:
        if mode in ('1', 'on', 'yes', 'true'):
            raise SystemExit('EEFAST: NFS_PS2_EEFAST=on but missing ' + ', '.join(str(pgo / n) for n in missing))
        reason = 'profile files missing: ' + ', '.join(str(pgo / n) for n in missing)
    else:
        return (['-DEEFAST=ON', '-DEEFAST_PGO_USE=' + str(pgo / FILES[0]), '-DEEFAST_COLD_LIST=' + str(pgo / FILES[1]),
                 '-DEEFAST_OFF_REASON='],
                f'EEFAST: ON (profile {pgo / FILES[0]}, seldom-run list {pgo / FILES[1]})')
    return (['-DEEFAST=OFF', '-DEEFAST_PGO_USE=', '-DEEFAST_COLD_LIST=', '-DEEFAST_OFF_REASON=' + reason],
            banner(['WARNING: EEFAST IS OFF: ' + reason,
                    'This runtime is the plain PS2_EE build: the main CPU (EE) runs about 15% slower than a normal Build.',
                    'The app will print "[ee] WARNING: PS2_EE plain build" at start-up.',
                    'tools/package.py will refuse this app unless it is given --allow-plain-ee.']))


if __name__ == '__main__':
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    args, note = eefast_args(sys.argv[1])
    print(note, flush=True)
    for build in sys.argv[2:]:
        if not (Path(build) / 'CMakeCache.txt').is_file():
            raise SystemExit('EEFAST: not a configured build folder: ' + build)
        subprocess.run(['cmake', *args, build], check=True, stdout=subprocess.DEVNULL)
        cache = (Path(build) / 'CMakeCache.txt').read_text().splitlines()
        print(build + ': ' + ' '.join(l for l in cache if l.split(':')[0] in ('EEFAST', 'EEFAST_OFF_REASON')), flush=True)
