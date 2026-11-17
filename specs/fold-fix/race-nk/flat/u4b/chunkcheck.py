#!/usr/bin/env python3
"""chunkcheck.py <chunk file> — race-nk flat U4b: read a VS flat map's chunk leaf (the probe's `dump`) as eve's reader
reads its header and type table (eve src/eve/flat/chunk.cljc header-ctx / parse-typetab at 036644a5c8; FORMAT-V1 §2, §6):
magic, version, kind, flags (WIDE bit 0, TYPES bit 2, required-feature bits 8-15), length = the bytes, root and every
table offset inside the chunk, and the type table [types varint] ([key length varint][key utf-8][fingerprint i64 LE]
[fields varint] ([code varint][class u8][arg varint])*)*. Prints what it read; exits 1 on any refusal."""
import struct, sys
b = open(sys.argv[1], 'rb').read()
def die(m): print('REFUSED', m); sys.exit(1)
def varint(p):
    v, s = 0, 0
    while True:
        x = b[p]; p += 1; v |= (x & 127) << s; s += 7
        if x < 128: return v, p
if len(b) < 32: die('shorter than a header')
if b[:4] != b'EVS1': die('bad magic')
ver, kind, flags = b[4], b[5], struct.unpack_from('<H', b, 6)[0]
length, root = struct.unpack_from('<II', b, 8)
nsym, nshape = struct.unpack_from('<HH', b, 16)
symtab, shapetab, typetab = struct.unpack_from('<III', b, 20)
print(f'version {ver} kind {kind} flags {flags:#x} (WIDE {flags & 1}, TYPES {(flags >> 2) & 1}) length {length} bytes {len(b)} '
      f'root {root} nsym {nsym} nshape {nshape} symtab {symtab} shapetab {shapetab} typetab {typetab}')
if ver != 1: die('version')
if flags >> 8: die('required feature bits set')
if length != len(b): die('length != bytes')
for nm, o in (('root', root), ('symtab', symtab), ('shapetab', shapetab), ('typetab', typetab)):
    if o and not (o < length): die(f'{nm} offset outside the chunk')
if bool(flags & 4) != bool(typetab): die('TYPES flag and typetab offset disagree')
if typetab:
    nt, p = varint(typetab)
    for i in range(nt):
        kl, p = varint(p); key = b[p:p + kl].decode('utf-8'); p += kl
        fp = struct.unpack_from('<q', b, p)[0]; p += 8
        nf, p = varint(p)
        fields = []
        for j in range(nf):
            code, p = varint(p); cls = b[p]; p += 1; arg, p = varint(p); fields.append((code, cls, arg))
        print(f'type {i}: key {key!r} fingerprint {fp} fields {fields}')
    if p > length: die('type table runs past the chunk')
    print(f'type table ends at {p} (chunk {length}); root node tag {b[root]:#x}')
print('ACCEPTED')
