"""Fingerprint the original ISO and generate a private, offline EE lift for this revision."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
from prepare import ROOT, external, run


def inspect(work, iso):
    if not iso.is_file():
        raise ValueError('Supply the original 2048-byte-sector PS2 ISO')
    tools = work/'tools'
    tools.mkdir(parents=True,exist_ok=True)
    run('xcrun','swiftc','-O',ROOT/'core/Disc.swift',ROOT/'tools/probe.swift','-o',tools/'probe')
    discs = work/'revisions'
    discs.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=discs) as temp:
        stage = Path(temp)
        boot = stage/'boot.elf'
        record = json.loads(subprocess.check_output([tools/'probe',iso,'--boot-out',boot]))
        dest = discs/record['imageSHA256']
        (stage/'inventory.json').write_text(json.dumps(record,indent=2)+'\n')
        if dest.exists():
            if json.loads((dest/'inventory.json').read_text()) != record:
                raise ValueError('Existing private inventory differs')
        else:
            stage.rename(dest)
    run(tools/'eerecomp',dest/'boot.elf','--out',dest/'ee','--stats')
    print(dest/'inventory.json')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=external)
    p.add_argument('iso',type=Path)
    args=p.parse_args()
    inspect(args.work,args.iso.resolve())
