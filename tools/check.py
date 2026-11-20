"""Exercise disc import, native dispatch and SPU2 offline using the public fixture."""
import argparse
import hashlib
from pathlib import Path
from prepare import ROOT,external,run
from compress_disc import compress


def check(work):
    fix=work/'fixture'
    evidence=work/'validation'
    evidence.mkdir(exist_ok=True)
    native=work/'upstream/native'
    extracted=evidence/'extracted-fixture'
    run('python3',native/'scripts/extract_disc.py','extract',fix/'PS2SDK.iso',extracted)
    (extracted/'original-image.sha256').write_text(hashlib.sha256((fix/'PS2SDK.iso').read_bytes()).hexdigest()+'\n')
    iso=fix/'PS2SDK.iso'
    compress(iso,{'bytes':iso.stat().st_size,'imageSHA256':hashlib.sha256(iso.read_bytes()).hexdigest()},evidence/'fixture.cso')
    t=work/'tools'
    run('xcrun','swiftc','-O',ROOT/'core/Disc.swift',ROOT/'core/Catalog.swift',ROOT/'core/Folder.swift',
        ROOT/'Tests/LibraryChecks.swift','-o',t/'library-check')
    run(t/'library-check',fix,evidence,extracted)
    run('xcrun','clang++','-arch','arm64','-std=c++20','-O2','-ffp-contract=off',
        '-I'+str(ROOT/'core'),'-I'+str(native/'runtime/include'),'-I'+str(native/'runtime/src'),
        '-Dgen=sdk_generated','-Dregister_generated_code=sdk_register_ee','-Dregister_generated_vu=sdk_register_vu',
        ROOT/'core/Runtime.cpp',ROOT/'core/Sound.cpp',native/'runtime/src/iop/spu2.cpp',
        *sorted((fix/'ee').glob('*.cpp')),*sorted((fix/'vu').glob('*.cpp')),fix/'iop.cpp',fix/'sound.cpp',
        ROOT/'Tests/NativeChecks.cpp','-o',t/'native-check')
    run(t/'native-check',fix/'HBRE_000.01',evidence)
    import wave
    with wave.open(str(evidence/'PS2SDK.wav'),'wb') as wav:
        wav.setparams((2,2,48000,0,'NONE','not compressed'))
        wav.writeframes((evidence/'fixture.s16le').read_bytes())


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=external)
    check(p.parse_args().work)
