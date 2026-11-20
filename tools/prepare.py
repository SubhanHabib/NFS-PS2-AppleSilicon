"""Build the public diagnostic and its static translations outside the checkout."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import sys
from lift_iop import translate

ROOT = Path(__file__).resolve().parents[1]
PIN = '74912bd8e57c327a02242cde4df36f12e986a2c0'
SDK_SHA = '6f6df659d2d49738f21f53a53c361a74182d0e4c2495e31e76972ff818bc21cb'


def run(*args):
    subprocess.run(args, check=True)


def external(path):
    path = Path(path).resolve()
    if path == ROOT or ROOT in path.parents or path in ROOT.parents:
        raise ValueError("Private build directory must be separate from the source checkout")
    return path


def prepare(work):
    upstream = work/'upstream/native'
    if not (upstream/'.git').exists():
        run('git', 'init', upstream)
        run('git', '-C', upstream, 'fetch', '--depth=1', 'https://github.com/exoteric33/ps2-native-recomp.git', PIN)
        run('git', '-C', upstream, 'checkout', '--detach', 'FETCH_HEAD')
    if subprocess.check_output(['git','-C',upstream,'rev-parse','HEAD'], text=True).strip() != PIN:
        raise ValueError('Translator checkout does not match pinned revision')
    tools = work/'tools'
    tools.mkdir(exist_ok=True)
    for exe, units in [('eerecomp','main r5900 elf analysis codegen eerecomp_gen snr2'), ('vurecomp','vurecomp vurecomp_gen')]:
        sources = [upstream/f'recomp/{n}.cpp' for n in units.split()]
        run('xcrun','clang++','-std=c++20','-O2','-I'+str(upstream/'runtime/include'),*sources,'-o',tools/exe)
    sdk = work/'toolchain/ps2dev'
    if not sdk.exists():
        archive = work/'toolchain/ps2dev-macos-latest.tar.gz'
        archive.parent.mkdir(exist_ok=True)
        if not archive.exists():
            run('curl','-fL','--retry','2','-o',archive,'https://github.com/ps2dev/ps2dev/releases/download/v2.0.0/'+archive.name)
        check_sdk(archive)
        run('tar','-xzf',archive,'-C',archive.parent)
    build_fixture(work, upstream, sdk)


def check_sdk(archive):
    h = hashlib.sha256()
    with archive.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024*1024), b''):
            h.update(chunk)
    if h.hexdigest() != SDK_SHA:
        raise ValueError('PS2 toolchain archive digest does not match v2.0.0')


def build_fixture(work, upstream, sdk):
    out = work/'fixture'
    out.mkdir(exist_ok=True)
    src = ROOT/'Fixtures'
    ee = sdk/'ee/bin/mips64r5900el-ps2-elf-gcc'
    run(sdk/'dvp/bin/dvp-as', '-o',out/'vu.o',src/'vector.vsm')
    run(sdk/'dvp/bin/dvp-objcopy','-I','elf32-little','-O','binary','-j','.vutext',out/'vu.o',out/'VECTOR.BIN')
    vu = (out/'VECTOR.BIN').read_bytes()
    if len(vu) != 24:
        raise ValueError(f'Expected three VU instruction pairs, got {len(vu)} bytes')
    words = [0x4a030000, *struct.unpack('<6I', vu), 0x14000000]
    (out/'vif.inc').write_text(', '.join(hex(w) for w in words))
    boot = out/'HBRE_000.01'
    run(ee,'-O2','-G0','-fno-pic','-mno-abicalls','-ffreestanding','-nostdlib','-D_EE',
        '-I'+str(sdk/'ps2sdk/common/include'),'-I'+str(out),'-Wl,--build-id=none','-T',src/'boot.ld',src/'boot.c','-o',boot)
    run(sdk/'iop/bin/mipsel-none-elf-as','-march=r3000','-o',out/'iop.o',src/'iop.s')
    iop = out/'IOP.BIN'
    run(sdk/'iop/bin/mipsel-none-elf-objcopy','-O','binary','-j','.text',out/'iop.o',iop)
    (out/'iop.cpp').write_text(translate(iop.read_bytes()))
    sound = out/'SOUND.BIN'
    run(sdk/'iop/bin/mipsel-none-elf-as','-march=r3000','-o',out/'sound.o',src/'sound.s')
    run(sdk/'iop/bin/mipsel-none-elf-objcopy','-O','binary','-j','.text',out/'sound.o',sound)
    (out/'sound.cpp').write_text(translate(sound.read_bytes(),name='sound_setup'))
    run(work/'tools/eerecomp',boot,'--out',out/'ee')
    # vurecomp reads desktop census snapshots named with the reachable-code FNV key.
    h = 0xcbf29ce484222325
    for pc in range(0,len(vu),8):
        for b in struct.pack('<I',pc)+vu[pc:pc+8]:
            h = ((h^b)*0x100000001b3) & 0xffffffffffffffff
    census = out/'census'
    census.mkdir(exist_ok=True)
    (census/f'{h:016X}_0000.bin').write_bytes(vu.ljust(16384,b'\0'))
    run(work/'tools/vurecomp',census,out/'vu')
    import runpy
    from unittest.mock import patch
    import time
    image_builder = runpy.run_path(str(upstream/'scripts/mkiso.py'))
    epoch = time.gmtime(946684800)
    with patch('time.gmtime', return_value=epoch):
        (out/'PS2SDK.iso').write_bytes(image_builder['build'](boot,[iop,sound]))
    digest = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
    revision = dict(id='sdk-fixture', title='PS2SDK diagnostic', serial=boot.name,
                    bootSHA256=digest(boot), required={'IOP.BIN;1':digest(iop),'SOUND.BIN;1':digest(sound)})
    (out/'catalog.json').write_text(json.dumps([revision], indent=2)+'\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('private_directory', type=external)
    prepare(parser.parse_args().private_directory)
