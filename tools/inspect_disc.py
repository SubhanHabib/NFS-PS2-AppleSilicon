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
            original = json.loads((dest/'inventory.json').read_text())
            old = {p['path']:p for p in original['discPrograms']}
            new = {p['path']:p for p in record['discPrograms']}
            if (any(record.get(k) != value for k,value in original.items() if k != 'discPrograms')
                    or any(new.get(path) != value for path,value in old.items())
                    or (dest/'boot.elf').read_bytes() != boot.read_bytes()):
                raise ValueError('Existing private inventory differs')
            if original != record:
                (stage/'inventory.json').replace(dest/'inventory.json')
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
