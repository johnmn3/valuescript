#!/usr/bin/env python3
"""patch-import.py IN OUT OLD-MODULE NEW-MODULE FIELD... — rename the import MODULE of each named function import
from OLD-MODULE to NEW-MODULE (the same length, so no size in the module changes) and write OUT. Exit 1 when a
named field is not an import of OLD-MODULE."""
import sys

def leb_u(b, i):
    r = s = 0
    while True:
        x = b[i]; i += 1
        r |= (x & 0x7f) << s; s += 7
        if x < 0x80:
            return r, i

def main():
    src, dst, old, new, fields = sys.argv[1], sys.argv[2], sys.argv[3].encode(), sys.argv[4].encode(), set(sys.argv[5:])
    if len(old) != len(new):
        sys.exit("patch-import: the new module name must have the old one's length (%d)" % len(old))
    b = bytearray(open(src, 'rb').read())
    if b[:4] != b'\0asm':
        sys.exit("patch-import: %s is not a wasm module" % src)
    i, done = 8, set()
    while i < len(b):
        sid = b[i]; size, j = leb_u(b, i + 1); end = j + size
        if sid == 2:                                   # the import section
            n, j = leb_u(b, j)
            for _ in range(n):
                ml, j = leb_u(b, j); ms = j; mod = bytes(b[j:j + ml]); j += ml
                fl, j = leb_u(b, j); fld = bytes(b[j:j + fl]).decode(); j += fl
                kind = b[j]; j += 1
                if kind == 0:   j = leb_u(b, j)[1]                                    # func: type index
                elif kind == 1: j += 1; fl2 = b[j]; j = leb_u(b, j + 1)[1]; j = leb_u(b, j)[1] if fl2 & 1 else j   # table
                elif kind == 2: fl2 = b[j]; j = leb_u(b, j + 1)[1]; j = leb_u(b, j)[1] if fl2 & 1 else j          # memory
                elif kind == 3: j += 2                                                # global: type, mut
                elif kind == 4: j += 1; j = leb_u(b, j)[1]                            # tag: attr, type index
                else: sys.exit("patch-import: unknown import kind %d" % kind)
                if kind == 0 and mod == old and fld in fields:
                    b[ms:ms + ml] = new; done.add(fld)
        i = end
    missing = fields - done
    if missing:
        sys.exit("patch-import: not imported from %s: %s" % (old.decode(), " ".join(sorted(missing))))
    open(dst, 'wb').write(b)

main()
