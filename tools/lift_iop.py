"""Translate straight-line R3000 leaf routines offline. Refuse all other control flow."""
import struct


def translate(code, entry=0, name='iop_leaf'):
    words = [w for w, in struct.iter_unpack("<I", code)]
    end = next((i for i, w in enumerate(words) if w == 0x03e00008), None)
    if end is None or end + 1 >= len(words) or any(words[end + 2:]):
        raise ValueError(f"IOP 0x{entry:08x}: expected a leaf ending in jr ra and one delay slot")
    lines = ['#include <cstdint>', 'namespace sdk_fixture {',
             'void iop_store16(uint32_t, uint16_t);', f'uint32_t {name}(uint32_t arg) {{', '    uint32_t r[32]{};', '    r[4] = arg;']
    for i, word in enumerate(words[:end + 2]):
        if i == end:
            continue
        rs, rt, rd = (word >> 21) & 31, (word >> 16) & 31, (word >> 11) & 31
        if word >> 26 == 9:
            target, value = rt, f'r[{rs}] + uint32_t({(word & 65535) - ((word & 32768) << 1)})'
        elif word >> 26 == 15 and rs == 0:
            target, value = rt, f'0x{(word & 65535) << 16:08x}u'
        elif word >> 26 == 13:
            target, value = rt, f'r[{rs}] | {word & 65535}u'
        elif word >> 26 == 41:
            offset = (word & 65535) - ((word & 32768) << 1)
            lines.append(f'    iop_store16(r[{rs}] + uint32_t({offset}), uint16_t(r[{rt}]));')
            continue
        elif word >> 26 == 0 and word & 63 == 33 and (word >> 6) & 31 == 0:
            target, value = rd, f'r[{rs}] + r[{rt}]'
        elif word >> 26 == 0 and word & 63 == 0 and rs == 0:
            target, value = rd, f'r[{rt}] << {(word >> 6) & 31}'
        else:
            raise ValueError(f"IOP 0x{entry + i * 4:08x}: unsupported 0x{word:08x}")
        if target:
            lines.append(f'    r[{target}] = {value};')
    return '\n'.join(lines + ['    return r[2];', '}', '}', ''])
