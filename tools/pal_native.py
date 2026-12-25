"""Prepare and build a strict, offline PAL Mac runner from owner-only captures."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import tempfile
from pal_reference import paths
from pal_iop import record as record_iop
from lift_trace import generate
from prepare import external, ROOT, run

# These targets (one per disc) were reported by the EE dispatcher on the supplied discs.
# Each is an entry to the program loaded separately after the boot ELF.
WINDOW = {'SLES_519.67':0x010486a4,'SLES_527.25':0x01c654a4,'SLES_535.59':0x01a5ba24,
          'SLUS_214.94':0x01ca00a4,'SLES_550.05':0x01c8d430,'SLES_553.53':0x01ca3e2c}


def prepare(work, boot, dest, serial, misses=()):
    capture = dest/'capture'
    pc = WINDOW[serial]
    base = (pc & ~0x3fff) - 0x1c000
    directory = dest/'offline-windows'
    directory.mkdir(exist_ok=True)
    roots = set()
    if serial == 'SLES_535.59':
        roots.add('532720')
    for replay in misses:
        row = re.search(r'strict PS2 result \d+: missing code at 0x([0-9A-Fa-f]+)',(replay/'run.log').read_text())
        if not row:
            continue
        address = int(row[1],16)
        if address >= 32<<20 or address%4:
            raise ValueError('EE miss outside physical instruction RAM')
        page = address & ~0x3fff
        with (replay/'miss.ram').open('rb') as ram:
            ram.seek(page)
            code=ram.read(min(0x8000,(32<<20)-page))
        if len(code)<address-page+4:
            raise ValueError('Truncated EE miss snapshot')
        name = f'{page:08X}_{hashlib.sha256(code).hexdigest()[:16].upper()}'
        (directory/(name+'.bin')).write_bytes(code)
        roots.update([f'{address:x}',f'{name}:{address-page:x}'])
    census = dest/'entry-census'
    observed = census/'entries.txt'
    if observed.exists():
        for line in set(observed.read_text().splitlines()):
            match = re.fullmatch(r'([0-9A-F]{8}_[0-9A-F]{16}):([0-9a-fA-F]+)', line)
            if not match:
                raise ValueError('Invalid recorded EE entry: '+line)
            name, offset = match.groups()
            image = census/(name+'.bin')
            if image.stat().st_size != 0x8000 or int(offset,16) >= 0x8000 or int(offset,16) % 4:
                raise ValueError('Invalid recorded EE image or entry: '+line)
            target = directory/image.name
            if not target.exists():
                shutil.copy2(image,target)
            roots.add(line)
    for log in (capture/'run.log',dest/'drive-ref/run.log',dest/'race-ref/run.log',dest/'event-reference/run.log',census/'run.log'):
        if log.exists():
            roots.update(re.findall(r"no translated code at 0x([0-9a-fA-F]+) \(the program's own code", log.read_text()))
    for dump in [dest/'trace/end.ram',capture/'end.ram',*sorted((dest/'strict-run').glob('miss*.ram'))]:
        with dump.open('rb') as f:
            f.seek(base)
            image = f.read(0x40000)
        if image[pc-base:pc-base+4] == bytes(4):
            continue
        name = f'{base:08X}_{hashlib.sha256(image).hexdigest()[:12]}'
        (directory/(name+'.bin')).write_bytes(image)
        roots.add(f'{name}:{pc-base:x}')
    entries = dest/'offline-entries.txt'
    seeds = dest/'extra-entries.txt'
    if seeds.exists(): roots.update(seeds.read_text().splitlines())
    sources = dest/'ref-ee'
    sources.mkdir(exist_ok=True)
    # The translator discards byte-identical overlays before reading their entry
    # names. A strict miss and the reference recorder can name the same page
    # differently, so merge their entry points onto a single image first.
    with tempfile.TemporaryDirectory(dir=dest) as unique, tempfile.TemporaryDirectory(dir=dest) as tmp:
        images, aliases = {}, {}
        for image in sorted(directory.glob('*.bin')):
            key = (image.stem.split('_',1)[0],hashlib.sha256(image.read_bytes()).digest())
            if key not in images:
                images[key] = image.stem
                os.link(image,Path(unique)/image.name)
            aliases[image.stem] = images[key]
        canonical = set()
        for root in roots:
            image,sep,offset = root.partition(':')
            canonical.add(aliases.get(image,image)+sep+offset)
        entries.write_text('\n'.join(sorted(canonical))+'\n')
        # Build 23: guesses in code windows must look like compiled code, so data headers next to sound code are not checked
        # (they change while the game runs, and the window then missed). EERECOMP_STRICT_WINDOWS=0 gives the old translation.
        os.environ.setdefault('EERECOMP_STRICT_WINDOWS','1')
        run(work/'retail/ref-tools/eerecomp',boot,'--out',tmp,'--overlays',unique,'--entries',entries)
        for f in Path(tmp).iterdir():
            target = sources/f.name
            if not target.is_file() or f.read_bytes()!=target.read_bytes(): shutil.copy2(f,target)
        for f in sources.iterdir():
            if not (Path(tmp)/f.name).exists(): f.unlink()
    generate(capture/'iop-pcs.bin',dest/'strict-iop')
    run(work/'retail/ref-tools/vurecomp',capture/'vu1',dest/'strict-vu','--vu0-dir',capture/'vu0')
    (dest/'intro.inc').write_text('')


def build(work, dest, serial, jobs):
    build_dir = dest/'strict-macosx'
    run('cmake','-S',ROOT/'retail','-B',build_dir,'-G','Ninja','-DCMAKE_BUILD_TYPE=Release',
        '-DCMAKE_CXX_FLAGS_RELEASE=-O1 -DNDEBUG','-DCMAKE_OSX_ARCHITECTURES=arm64',
        '-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0','-DNFS_BOOT_SERIAL='+serial,'-DNFS_PAL='+('ON' if serial.startswith('SLES') else 'OFF'),
        '-DREFERENCE='+str(work/'upstream/hp2/.local/ps2-native-recomp'),'-DPRIVATE='+str(dest))
    run('cmake','--build',build_dir,'--parallel',str(jobs))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work',type=external)
    parser.add_argument('iso',type=Path)
    parser.add_argument('-j',type=int,default=4)
    parser.add_argument('--miss-dir',action='append',default=[],type=Path,help='Private strict replay with run.log and miss.ram')
    a=parser.parse_args()
    r,boot,dest=paths(a.work,a.iso.resolve())
    record_iop(a.iso.resolve(),r,dest/'capture')
    prepare(a.work,boot,dest,r['serial'],a.miss_dir)
    build(a.work,dest,r['serial'],a.j)
