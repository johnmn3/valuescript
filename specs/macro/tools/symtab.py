#!/usr/bin/env python3
# symtab.py <image.symtab> [kind] — the rows of an image's sealed symbol table (the format term/hosts/c/vs-embed.c
# read_symtab reads: `VSYMSEAL` + 44 bytes, then `VSYM`: nrows @16, rows @20, pool @32; a row is 24 B — key offset u32,
# key length u16, kind u8 @6, n u8 @7, function index i32 @8). Prints a count per kind; with a kind, that kind's rows
# as `<key>\t<n>\t<function index>` (kind 5 = a leg, the row a loaded record's leg import binds through).
import collections, struct, sys
d = open(sys.argv[1], 'rb').read()
o = 52 if d[:8] == b'VSYMSEAL' else 0
img = d[o:]
assert img[:4] == b'VSYM', 'not a symbol table'
nrows, roff = struct.unpack_from('<II', img, 16); poff, = struct.unpack_from('<I', img, 32)
rows = []
for i in range(nrows):
    r = roff + 24 * i
    ko, kl = struct.unpack_from('<IH', img, r); kind, n = img[r + 6], img[r + 7]; fi, = struct.unpack_from('<i', img, r + 8)
    rows.append((kind, img[poff + ko: poff + ko + kl].decode('utf-8', 'replace'), n, fi))
if len(sys.argv) > 2:
    for k, key, n, fi in rows:
        if k == int(sys.argv[2]): print('%s\t%d\t%d' % (key, n, fi))
else:
    c = collections.Counter(k for k, *_ in rows)
    print('rows', nrows, '·', ' '.join('kind %d: %d' % kv for kv in sorted(c.items())))
