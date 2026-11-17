#!/usr/bin/env python3
"""M19: insert a metadata.code.branch_hint custom section into probe.wasm.
Format (WebAssembly branch-hinting proposal, Overview.md):
  section = vec(func_hints); func_hints = funcidx, vec(hint)
  hint = (offset u32, 1 u32, meaning u32)  meaning: 0=likely false, 1=likely true
  offset = byte offset of the br_if/if instruction relative to the start of
           the function's locals declaration (i.e. within the func body as
           stored: body = size, locals, code...; offset counts from locals).
The section must appear before the Code section.
We hint the `if` in func index 1 (export "run"): find the 0x04 (if) opcode
that follows the i64.and/const pattern by scanning the code section for the
if instruction preceding the call to $rare — simpler: scan func 1's body for
the byte sequence of `if` (0x04 0x40) that occurs after an `i32.eqz` (0x45).
"""
import struct, sys

def leb_u(n):
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        if n: out.append(b | 0x80)
        else: out.append(b); return bytes(out)

def read_leb_u(buf, i):
    r = 0; s = 0
    while True:
        b = buf[i]; i += 1
        r |= (b & 0x7F) << s; s += 7
        if not (b & 0x80): return r, i

data = bytearray(open(sys.argv[1], 'rb').read())
assert data[:4] == b'\0asm'
# walk sections
i = 8; sections = []
while i < len(data):
    sid = data[i]; size, j = read_leb_u(data, i + 1)
    sections.append((sid, i, j, size))
    i = j + size
code = next(s for s in sections if s[0] == 10)
_, code_hdr, code_body, code_size = code
# parse code section: count, then per-func (size, body)
p = code_body
count, p = read_leb_u(data, p)
funcs = []
for _ in range(count):
    fsize, q = read_leb_u(data, p)
    funcs.append((p, q, fsize))  # p=size field start, q=body start (locals)
    p = q + fsize
# func index 1 in code = second defined func ($rare is 0, run is 1)
fstart, fbody, fsize = funcs[1]
body = bytes(data[fbody:fbody + fsize])
# find i32.eqz (0x45) followed by if (0x04)
off = None
for k in range(len(body) - 1):
    if body[k] == 0x45 and body[k + 1] == 0x04:
        off = k + 1  # offset of the if opcode, relative to locals start
        break
assert off is not None, "if instruction not found"
meaning = int(sys.argv[3])  # 0 = likely false (correct), 1 = likely true (wrong)
hint = leb_u(off) + leb_u(1) + leb_u(meaning)
func_hints = leb_u(1) + leb_u(1) + hint  # funcidx 1, vec len 1
payload = leb_u(1) + func_hints          # vec len 1
name = b"metadata.code.branch_hint"
section = b"\x00" + leb_u(len(name) + len(leb_u(len(name))) + len(payload) - len(leb_u(len(name))))  # placeholder, fixed below
content = leb_u(len(name)) + name + payload
section = b"\x00" + leb_u(len(content)) + content
out = bytes(data[:code_hdr]) + section + bytes(data[code_hdr:])
open(sys.argv[2], 'wb').write(out)
print(f"hinted if at func1 body offset {off}, meaning={meaning}, wrote {sys.argv[2]} ({len(out)} bytes)")
