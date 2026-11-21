"""Lift relocated executable sections from the PAL discs' embedded IOP drivers."""
import hashlib
import re
import struct


def executable_sections(bundle):
    for start in (match.start() for match in re.finditer(b'\x7fELF',bundle)):
        elf = memoryview(bundle)[start:]
        if len(elf)<52 or elf[4:7]!=b'\x01\x01\x01':
            continue
        header = struct.unpack_from('<16sHHIIIIIHHHHHH',elf)
        if header[1] not in (0xff80,0xff81) or header[2]!=8:
            continue
        shoff,shsize,count = header[6],header[11],header[12]
        if shsize!=40 or shoff+shsize*count>len(elf):
            raise ValueError('Invalid embedded IRX section table')
        name = None
        ranges = []
        headers=[struct.unpack_from('<10I',elf,shoff+number*shsize) for number in range(count)]
        relocations={}
        for _,kind,_,_,offset,size,_,target,_,stride in headers:
            if kind==9:
                if stride!=8 or size%8 or offset+size>len(elf):
                    raise ValueError('Invalid IRX relocation table')
                relocations[target]={address for address,_ in struct.iter_unpack('<II',elf[offset:offset+size])}
        for number,(_,kind,flags,address,offset,size,*_) in enumerate(headers):
            if kind==0x70000080 and size>26:
                if offset+size>len(elf): raise ValueError('Invalid IRX module name')
                name=bytes(elf[offset+26:offset+size]).split(b'\0')[0].decode('ascii')
            if kind==1 and flags&4:
                if size%4 or offset+size>len(elf): raise ValueError('Invalid IRX text section')
                ranges.append((address,bytes(elf[offset:offset+size]),relocations.get(number,set())))
        if name and ranges: yield name,ranges


def record(iso,inventory,capture):
    bases = {name:int(address,16) for name,address in re.findall(
        r'^\[iop\] module \d+ (\S+) at (0x[0-9A-Fa-f]+)',(capture/'run.log').read_text(),re.M)}
    with (capture/'end.ram').open('rb') as f:
        f.seek(32<<20)
        ram=f.read(2<<20)
    if len(ram)!=2<<20 or not bases:
        raise ValueError('Missing comparison IOP RAM or loaded module addresses')
    pairs = bytearray()
    seen = set()
    with iso.open('rb') as image:
        for rec in inventory['discPrograms']:
            if not rec['path'].upper().split(';')[0].endswith('.BUN'): continue
            bundle=bytearray()
            for extent in rec['extents']:
                image.seek(2048*extent['sector']);bundle.extend(image.read(extent['bytes']))
            if hashlib.sha256(bundle).hexdigest()!=rec['sha256']:
                raise ValueError('Private driver bundle hash differs: '+rec['path'])
            for name,sections in executable_sections(bundle):
                if name not in bases or name in seen: continue
                pending=bytearray()
                equal=total=0
                for address,original,relocated in sections:
                    pc=bases[name]+address
                    if pc+len(original)>len(ram): raise ValueError('IRX text outside captured RAM')
                    for off in range(0,len(original),4):
                        word=ram[pc+off:pc+off+4]
                        if address+off not in relocated:
                            equal+=word==original[off:off+4];total+=1
                        pending.extend(struct.pack('<I',pc+off)+word)
                # Relocated pointers and resolved library veneers can differ. A
                # matching majority identifies the resident revision of the code.
                if total and equal*4 >= total*3:
                    seen.add(name);pairs.extend(pending)
    if not seen: raise ValueError('No resident driver text matched a supplied IRX bundle')
    (capture/'iop-sections.bin').write_bytes(pairs)
    print(f'{len(pairs)//8} IOP words from {len(seen)} resident IRX drivers')
