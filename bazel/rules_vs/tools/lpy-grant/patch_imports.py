#!/usr/bin/env python3
"""Rewrite denied-only preview1 import module names in a wasm (same-length).

Mechanical applicator for the :lpy spawn grant. The denied name list is
produced by vs.toolchain.lpy-grant (checked in as denied-names.txt).
Usage: patch_imports.py MODULE.wasm denied-names.txt
"""
import sys

def uleb(data, i):
    n = 0
    s = 0
    while True:
        b = data[i]
        i += 1
        n |= (b & 0x7F) << s
        if b & 0x80 == 0:
            return n, i
        s += 7

def main(argv):
    if len(argv) != 3:
        sys.exit("usage: patch_imports.py MODULE.wasm denied-names.txt")
    path, names_path = argv[1], argv[2]
    deny = {ln.strip() for ln in open(names_path, encoding="utf-8")
            if ln.strip() and not ln.startswith("#")}
    host = b"wasi_snapshot_preview1"
    alias = b"lpy_denied_preview1___"
    if len(host) != len(alias):
        sys.exit("denied module name length mismatch")
    data = bytearray(open(path, "rb").read())
    if data[:8] != b"\x00asm\x01\x00\x00\x00":
        sys.exit("not a wasm module")
    i = 8
    npatch = 0
    while i < len(data):
        sid = data[i]
        i += 1
        size, i = uleb(data, i)
        start, end = i, i + size
        if sid == 2:
            n, j = uleb(data, start)
            for _ in range(n):
                nl, j = uleb(data, j)
                mo, me = j, j + nl
                j = me
                nl, j = uleb(data, j)
                no, ne = j, j + nl
                name = data[no:ne].decode()
                j = ne
                kind = data[j]
                j += 1
                if kind != 0:
                    sys.exit("non-func import %s" % name)
                _, j = uleb(data, j)
                if name in deny and data[mo:me] == host:
                    data[mo:me] = alias
                    npatch += 1
            break
        i = end
    open(path, "wb").write(data)
    print("lpy_action.sh: grant-patched %d imports" % npatch, file=sys.stderr)
    return 0

if __name__ == "__main__":
    sys.exit(main(sys.argv))
