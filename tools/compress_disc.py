"""Make a private, lossless CISO v1 disc from a previously fingerprinted PS2 ISO."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import struct
import tempfile
import zlib
from prepare import external

BLOCK = 64 * 1024
ALIGN = 2
HEADER = struct.Struct('<4sIQIBB2x')


def compress(source, inventory, dest):
    size = source.stat().st_size
    if size != inventory['bytes']:
        raise ValueError('Source size differs from the disc inventory')
    count = (size + BLOCK - 1) // BLOCK
    table = []
    digest = hashlib.sha256()
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as td:
        staged = Path(td)/'disc.cso'
        with source.open('rb') as iso, staged.open('w+b') as out:
            out.write(HEADER.pack(b'CISO', HEADER.size, size, BLOCK, 1, ALIGN))
            out.seek(4*(count+1), 1)
            for _ in range(count):
                raw = iso.read(BLOCK)
                encoder = zlib.compressobj(6, zlib.DEFLATED, -15)
                packed = encoder.compress(raw) + encoder.flush()
                plain = len(packed) >= len(raw)
                offset = out.tell() >> ALIGN
                if offset >= 0x80000000:
                    raise ValueError('CISO index exceeds 31 bits')
                table.append(offset | (0x80000000 if plain else 0))
                out.write(raw if plain else packed)
                out.write(bytes((-out.tell()) % (1 << ALIGN)))
                digest.update(raw)
            table.append(out.tell() >> ALIGN)
            out.seek(HEADER.size)
            out.write(struct.pack(f'<{len(table)}I', *table))
        if digest.hexdigest() != inventory['imageSHA256']:
            raise ValueError('Source SHA-256 differs from the disc inventory')
        os.replace(staged, dest)
    print(dest, dest.stat().st_size, flush=True)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('iso', type=Path)
    p.add_argument('inventory', type=Path)
    p.add_argument('output', type=external)
    a = p.parse_args()
    compress(a.iso, json.loads(a.inventory.read_text()), a.output)
