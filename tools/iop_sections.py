"""Read executable IRX sections at their observed load addresses from a private RAM snapshot."""
import argparse
import json
from pathlib import Path
import re
import struct
from prepare import external


def capture(work,image):
    trace=work/'retail/trace'
    inventory=json.loads((work/'retail/inventory.json').read_text())
    records={e['path'].upper():e for e in inventory['discPrograms']}
    modules={}
    for line in (trace/'warmup.log').read_text().splitlines():
        if line.startswith('[loadfile] cdrom:'):
            path=line.split(':',1)[1].lstrip('\\').replace('\\','/').upper()+';1'
        m=re.match(r'\[iop\] module \d+ (\w+) at (0x\w+) size (0x\w+) entry',line)
        if m:
            assert Path(path.split(';')[0]).stem==m[1]
            modules[path]=int(m[2],16)
    ram=(trace/'warmup.ram').read_bytes()[32<<20:34<<20]
    if len(ram)!=2<<20 or not modules: raise ValueError('Missing RAM or module inventory')
    with image.open('rb') as disc,(trace/'iop-sections.bin').open('wb') as output:
        for path,base in modules.items():
            data=bytearray()
            for extent in records[path]['extents']:
                disc.seek(extent['sector']*2048)
                data.extend(disc.read(extent['bytes']))
            header=struct.unpack_from('<16sHHIIIIIHHHHHH',data)
            for i in range(header[-2]):
                _,kind,flags,addr,offset,size,*_=struct.unpack_from('<10I',data,header[6]+i*header[-3])
                if kind!=1 or not flags&4: continue
                if size%4 or base+addr+size>len(ram): raise ValueError('Invalid IRX executable section')
                for pc in range(base+addr,base+addr+size,4):
                    output.write(struct.pack('<I',pc)+ram[pc:pc+4])
    print('Recorded executable sections for',len(modules),'loaded modules')

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work',type=external);parser.add_argument('iso',type=Path)
    args=parser.parse_args();capture(args.work,args.iso)
