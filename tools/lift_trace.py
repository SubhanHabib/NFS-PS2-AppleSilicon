"""Ahead-of-time R3000A translation of privately observed relocated program images.

Each case specializes one absolute guest PC and instruction at build time.
Generated code checks the bytes at that address before allowing the native
operation. An unobserved PC or different code image returns to the miss handler.
"""
from collections import defaultdict
from pathlib import Path
import struct


def emit(pc, w):
    op = w >> 26
    s,t,d = ((w >> i)&31 for i in (21,16,11))
    rs,rt,rd = (f'c.r[{n}]' for n in (s,t,d))
    fn,sh,ui = w&63,(w>>6)&31,w&65535
    imm = ui - (65536 if ui&32768 else 0)
    addr = f'({rs}+uint32_t({imm}))'
    branch = f'0x{(pc+4+imm*4)&0xffffffff:08x}u'
    def assign(reg, value):
        return f'{reg}={value};'
    if op == 0:
        cases={0:f'{rt} << {sh}',2:f'{rt} >> {sh}',3:f'int32_t({rt}) >> {sh}',
               4:f'{rt} << ({rs}&31)',6:f'{rt} >> ({rs}&31)',7:f'int32_t({rt}) >> ({rs}&31)',
               16:'c.hi',18:'c.lo',32:f'{rs}+{rt}',33:f'{rs}+{rt}',34:f'{rs}-{rt}',35:f'{rs}-{rt}',
               36:f'{rs}&{rt}',37:f'{rs}|{rt}',38:f'{rs}^{rt}',39:f'~({rs}|{rt})',
               42:f'int32_t({rs})<int32_t({rt})',43:f'{rs}<{rt}'}
        if fn in cases: return assign(rd,cases[fn]) if d else ''
        if fn==8: return f'c.npc={rs};'
        if fn==9: return f'auto target={rs}; {rd}=0x{pc+8:x}u; c.npc=target;'
        if fn==12: return f'kernel::syscall(c,0x{pc:x}u);'
        if fn==15: return ''
        if fn==17: return assign('c.hi',rs)
        if fn==19: return assign('c.lo',rs)
        if fn in (24,25):
            mul=f'int64_t(int32_t({rs}))*int32_t({rt})' if fn==24 else f'uint64_t({rs})*{rt}'
            return f'uint64_t v={mul}; c.lo=uint32_t(v); c.hi=uint32_t(v>>32);'
        if fn in (26,27): return f'iop_divide<{str(fn==26).lower()}>(c,{rs},{rt});'
    if op in (2,3):
        link=f'c.r[31]=0x{pc+8:x}u;' if op==3 else ''
        return link+f'c.npc=0x{((pc+4)&0xf0000000)|((w&0x3ffffff)<<2):x}u;'
    conditions={4:f'{rs}=={rt}',5:f'{rs}!={rt}',6:f'int32_t({rs})<=0',7:f'int32_t({rs})>0'}
    if op in conditions: return f'if ({conditions[op]}) c.npc={branch};'
    if op==1 and t in (0,1,16,17):
        link=f'c.r[31]=0x{pc+8:x}u;' if t&16 else ''
        return f'bool take=int32_t({rs}) '+('>=0;' if t&1 else '<0;')+link+f'if(take)c.npc={branch};'
    immediate={8:addr,9:addr,10:f'int32_t({rs}) < {imm}',11:f'{rs}<uint32_t({imm})',12:f'{rs}&{ui}u',
               13:f'{rs}|{ui}u',14:f'{rs}^{ui}u',15:f'0x{ui<<16:08x}u'}
    if op in immediate: return assign(rt,immediate[op]) if t else ''
    if op==16:
        if s==0: return assign(rt,{12:'c.status',13:'c.cause',14:'c.epc',15:'31u'}.get(d,'0u'))
        if s==4: return {12:f'kernel::set_status(c,{rt});',13:assign('c.cause',rt),14:assign('c.epc',rt)}.get(d,'')
        if fn==16: return 'c.status=(c.status&~15u)|((c.status>>2)&15u);'
    reads={32:('int8_t','read8'),33:('int16_t','read16'),35:('uint32_t','read32'),36:('uint32_t','read8'),37:('uint32_t','read16')}
    if op in reads:
        ty,read=reads[op]; return assign(rt,f'{ty}({read}({addr}))')
    if op in (40,41,43): return f'write{ {40:8,41:16,43:32}[op]}({addr},{rt});'
    if op in (34,38,42,46):
        return f'iop_merge<{op}>(c,{t},{addr});'
    if op==47: return ''
    if op==63: return f'c.pc=c.r[31]; c.npc=c.pc+4; call_hle(c,{w&0x3ffffff}u);'
    return None


def generate(trace,out):
    out.mkdir(exist_ok=True,parents=True)
    pages=defaultdict(lambda:defaultdict(set))
    # iop-extra-sections.bin (pal_iop.record_extra): text of drivers the game loads after the capture (UG2 Online menu), read
    # from strict miss snapshots. Optional; without it the tables are as before.
    data=b''.join(p.read_bytes() for p in [trace,trace.with_name('iop-sections.bin'),trace.with_name('iop-extra-sections.bin')]
                  if p.exists())
    for pc,w in struct.iter_unpack('<II',data[:len(data)//8*8]):
        pages[pc>>12][pc].add(w)
    prototypes=[]
    entries=[]
    count=0
    for page,pcs in sorted(pages.items()):
        fn=f'iop_{page:05x}'
        prototypes.append(f'bool {fn}(Cpu&,uint32_t);')
        entries.append(f'case {page}u: return {fn}(c,pc);')
        lines=['#include "IOP.h"','namespace ps2::iop {',f'bool {fn}(Cpu &c,uint32_t pc) {{',
               '    const uint32_t image=ram32(pc);','    switch (pc) {']
        for pc,words in sorted(pcs.items()):
            lines.append(f'    case 0x{pc:08x}u:')
            for w in sorted(words):
                statement=emit(pc,w)
                if statement is None: continue
                count+=1
                lines += [f'        if (image==0x{w:08x}u) {{',
                          f'            c.pc=c.npc; c.npc+=4; {statement}', '            return true;', '        }']
            lines.append('        return false;')
        lines+=['    default: return false;', '    }','}', '}']
        path=out/f'{fn}.cpp'
        code='\n'.join(lines)+'\n'
        if not path.exists() or path.read_text()!=code: path.write_text(code)
    names={f'iop_{p:05x}.cpp' for p in pages}
    for obsolete in out.glob('iop_*.cpp'):
        if obsolete.name not in names: obsolete.unlink()
    (out/'table.cpp').write_text('\n'.join(['#include "IOP.h"','namespace ps2::iop {',*prototypes,
        'bool hp2_iop_dispatch(Cpu &c,uint32_t pc) { switch(pc>>12) {',*entries,'default:return false; } }','}'])+'\n')
    print(f'{count} native IOP PC/word pairs in {len(pages)} pages')
