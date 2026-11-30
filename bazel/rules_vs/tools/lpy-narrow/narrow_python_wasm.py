#!/usr/bin/env python3
"""Deterministic internalization of ungranted preview1 imports in python.wasm.

Converts each named wasi_snapshot_preview1 import into an internally defined
function (empty environ/args, no-op sched_yield, trap on random/sockets,
proc_exit(0) returns / nonzero traps, fd_read/fd_write via fd_pread/fd_pwrite,
poll_oneoff fires clocks and non-stdin fds immediately). The import section of
the result contains only granted (or empty-cap) preview1 names.

Usage:
  narrow_python_wasm.py IN.wasm OUT.wasm
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

INTERNALIZE = [
    "args_get",
    "args_sizes_get",
    "environ_get",
    "environ_sizes_get",
    "random_get",
    "proc_exit",
    "sched_yield",
    "sock_accept",
    "sock_recv",
    "sock_send",
    "sock_shutdown",
    "fd_read",
    "fd_write",
    "poll_oneoff",
]
HOST = b"wasi_snapshot_preview1"

# Needed by fd_read/fd_write/poll (the last is unused in the poll body but kept
# imported on the module as a granted clock import already present).
HELPERS = ("fd_tell", "fd_pread", "fd_seek", "fd_pwrite", "path_open", "fd_close")


def uleb_val(d: bytes, i: int) -> tuple[int, int]:
    n = 0
    s = 0
    while True:
        b = d[i]
        i += 1
        n |= (b & 0x7F) << s
        if b < 0x80:
            return n, i
        s += 7
        if s > 63:
            raise ValueError("uleb too long")


def uleb_end(d: bytes, i: int) -> int:
    while d[i] >= 0x80:
        i += 1
    return i + 1


def enc_u(n: int) -> bytes:
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def enc_s(n: int) -> bytes:
    out = bytearray()
    while True:
        b = n & 0x7F
        n_next = n >> 7  # arithmetic for negatives in Python? use:
        # Python's >> on negatives is arithmetic, but we need floor div toward -inf
        if n < 0:
            n_next = (n + 2**7) // 128 * -1 if False else (n >> 7)
        else:
            n_next = n >> 7
        # correct signed LEB:
        done = (n_next == 0 and (b & 0x40) == 0) or (n_next == -1 and (b & 0x40) != 0)
        # recompute n_next properly
        # standard algorithm:
        break
    # rewrite properly below
    raise AssertionError


def enc_s(n: int) -> bytes:  # noqa: F811
    out = bytearray()
    while True:
        byte = n & 0x7F
        n >>= 7
        # Python arithmetic shift keeps sign
        if (n == 0 and (byte & 0x40) == 0) or (n == -1 and (byte & 0x40) != 0):
            out.append(byte)
            return bytes(out)
        out.append(byte | 0x80)


def sections(data: bytes) -> list[tuple[int, int, int, int]]:
    """[(id, payload_start, payload_end, header_start), ...]"""
    if data[:8] != b"\x00asm\x01\x00\x00\x00":
        raise SystemExit("not a wasm module")
    i = 8
    out = []
    while i < len(data):
        hs = i
        sid = data[i]
        i += 1
        size, i = uleb_val(data, i)
        out.append((sid, i, i + size, hs))
        i = i + size
    return out


def parse_imports(data: bytes, start: int, end: int):
    n, i = uleb_val(data, start)
    imps = []
    for idx in range(n):
        rec_s = i
        nl, i = uleb_val(data, i)
        mod = data[i : i + nl]
        i += nl
        nl, i = uleb_val(data, i)
        name = data[i : i + nl]
        i += nl
        kind = data[i]
        i += 1
        typ = None
        if kind == 0:
            typ, i = uleb_val(data, i)
        else:
            raise SystemExit(f"non-func import {name!r}")
        imps.append({"i": idx, "module": mod, "name": name.decode(), "kind": kind, "type": typ, "raw": data[rec_s:i]})
    if i != end:
        raise SystemExit(f"import section overrun {i} != {end}")
    return imps


def parse_func_section(data: bytes, start: int, end: int) -> list[int]:
    n, i = uleb_val(data, start)
    types = []
    for _ in range(n):
        t, i = uleb_val(data, i)
        types.append(t)
    if i != end:
        raise SystemExit("func section overrun")
    return types


def parse_code_section(data: bytes, start: int, end: int) -> list[bytes]:
    n, i = uleb_val(data, start)
    bodies = []
    for _ in range(n):
        sz, i = uleb_val(data, i)
        bodies.append(data[i : i + sz])  # locals+expr, no size prefix
        i += sz
    if i != end:
        raise SystemExit("code section overrun")
    return bodies


def memarg_end(d: bytes, p: int) -> int:
    flags, q = uleb_val(d, p)
    q = uleb_end(d, p)
    if flags & 64:
        q = uleb_end(d, q)
    return uleb_end(d, q)


def blocktype_end(d: bytes, p: int) -> int:
    x = d[p]
    if x == 0x40 or (0x6F <= x <= 0x7F):
        return p + 1
    return uleb_end(d, p)


def catches_end(d: bytes, p: int) -> int:
    m, p = uleb_val(d, p)
    # p already at after count via uleb_val; wait, uleb_val returns new i
    # actually after uleb_val, p is after count. But we need to start after count.
    # reconstruct:
    raise AssertionError


def catches_end(d: bytes, p: int) -> int:  # noqa: F811
    m, p = uleb_val(d, p)
    for _ in range(m):
        kk = d[p]
        q = uleb_end(d, p + 1)
        p = uleb_end(d, q) if kk < 2 else q
    return p


def lebs_end(d: bytes, p: int, k: int) -> int:
    for _ in range(k):
        p = uleb_end(d, p)
    return p


def instr_end(d: bytes, p: int) -> int:
    op = d[p]
    q = p + 1
    if op in (0x02, 0x03, 0x04, 0x06):
        return blocktype_end(d, q)
    if op == 0x1F:
        return catches_end(d, blocktype_end(d, q))
    if op in (0x10, 0x12, 0xD2):
        return uleb_end(d, q)
    if op in (0x11, 0x13):
        return uleb_end(d, uleb_end(d, q))
    if op in (0x0C, 0x0D, 0x07, 0x18, 0x08, 0x09, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x41, 0x42):
        return uleb_end(d, q)
    if op in (0x3F, 0x40, 0xD0):
        return q + 1
    if op == 0x43:
        return q + 4
    if op == 0x44:
        return q + 8
    if op == 0x0E:
        n, _ = uleb_val(d, q)
        return lebs_end(d, uleb_end(d, q), n + 1)
    if op == 0x1C:
        n, r = uleb_val(d, q)
        return r + n
    if op == 0xFC:
        sub, _ = uleb_val(d, q)
        r = uleb_end(d, q)
        if sub <= 7:
            return r
        if sub == 10:
            return r + 2
        if sub == 11:
            return r + 1
        if sub == 8:
            return uleb_end(d, r) + 1
        if sub in (9, 13):
            return uleb_end(d, r)
        if sub in (12, 14):
            return uleb_end(d, uleb_end(d, r))
        if 15 <= sub <= 17:
            return uleb_end(d, r)
        return -1
    if op == 0xFE:
        sub, _ = uleb_val(d, q)
        r = uleb_end(d, q)
        if sub == 3:
            return r + 1
        return uleb_end(d, uleb_end(d, r))
    if 0x28 <= op <= 0x3E:
        return memarg_end(d, q)
    if (
        op <= 0x01
        or op in (0x05, 0x0B, 0x0F, 0x1A, 0x1B, 0xD1, 0x0A, 0x19)
        or (0x45 <= op <= 0xC4)
    ):
        return q
    return -1


def rewrite_funcidx_in_expr(d: bytes, start: int, end: int, imap: list[int]) -> bytes:
    """Rewrite call / return_call / ref.func targets in [start, end)."""
    out = bytearray()
    p = start
    while p < end:
        op = d[p]
        if op in (0x10, 0x12, 0xD2):
            idx, q = uleb_val(d, p + 1)
            if idx >= len(imap):
                raise SystemExit(f"funcidx {idx} out of range at {p}")
            out.append(op)
            out.extend(enc_u(imap[idx]))
            p = q
            continue
        q = instr_end(d, p)
        if q < 0 or q > end:
            raise SystemExit(f"unhandled opcode 0x{op:02x} at {p} (end={q})")
        out.extend(d[p:q])
        p = q
    if p != end:
        raise SystemExit("expr walk overrun")
    return bytes(out)


def rewrite_body(body: bytes, imap: list[int]) -> bytes:
    # body = locals vec + expr
    nloc, i = uleb_val(body, 0)
    for _ in range(nloc):
        _, i = uleb_val(body, i)  # count
        i += 1  # valtype
    expr = rewrite_funcidx_in_expr(body, i, len(body), imap)
    return body[:i] + expr


# --- stub assembler ----------------------------------------------------------

I32, I64 = 0x7F, 0x7E


def emit_locals(groups: list[tuple[int, int]]) -> bytes:
    out = bytearray(enc_u(len(groups)))
    for cnt, ty in groups:
        out.extend(enc_u(cnt))
        out.append(ty)
    return bytes(out)


def op(*bs) -> bytes:
    return bytes(bs)


def i32_const(n: int) -> bytes:
    return bytes([0x41]) + enc_s(n)


def i64_const(n: int) -> bytes:
    return bytes([0x42]) + enc_s(n)


def local_get(n: int) -> bytes:
    return bytes([0x20]) + enc_u(n)


def local_set(n: int) -> bytes:
    return bytes([0x21]) + enc_u(n)


def global_get(n: int) -> bytes:
    return bytes([0x23]) + enc_u(n)


def global_set(n: int) -> bytes:
    return bytes([0x24]) + enc_u(n)


def call(n: int) -> bytes:
    return bytes([0x10]) + enc_u(n)


def i32_store(align=2, offset=0) -> bytes:
    return bytes([0x36]) + enc_u(align) + enc_u(offset)


def i32_load(align=2, offset=0) -> bytes:
    return bytes([0x28]) + enc_u(align) + enc_u(offset)


def i32_load8_u(align=0, offset=0) -> bytes:
    return bytes([0x2D]) + enc_u(align) + enc_u(offset)


def i32_store8(align=0, offset=0) -> bytes:
    return bytes([0x3A]) + enc_u(align) + enc_u(offset)


def i32_store16(align=1, offset=0) -> bytes:
    return bytes([0x3B]) + enc_u(align) + enc_u(offset)


def i64_load(align=3, offset=0) -> bytes:
    return bytes([0x29]) + enc_u(align) + enc_u(offset)


def i64_store(align=3, offset=0) -> bytes:
    return bytes([0x37]) + enc_u(align) + enc_u(offset)


def finish(locals_b: bytes, insts: bytes) -> bytes:
    return locals_b + insts + bytes([0x0B])


def stub_zero_sizes() -> bytes:
    # (param count bufsize) (result i32)  store 0,0, return 0
    inst = (
        local_get(0)
        + i32_const(0)
        + i32_store()
        + local_get(1)
        + i32_const(0)
        + i32_store()
        + i32_const(0)
    )
    return finish(emit_locals([]), inst)


def stub_const0() -> bytes:
    return finish(emit_locals([]), i32_const(0))


def stub_unreachable() -> bytes:
    return finish(emit_locals([]), bytes([0x00]))  # unreachable


def stub_proc_exit() -> bytes:
    # (param $code i32) ; if nonzero, unreachable
    inst = local_get(0) + bytes([0x04, 0x40, 0x00, 0x0B])  # if void; unreachable; end
    return finish(emit_locals([]), inst)


def stub_fd_read(idx_tell: int, idx_pread: int, idx_seek: int, sp: int = 0) -> bytes:
    # params: fd, iovs, iovs_len, nread
    # locals: sp0 i32, tmp i32, err i32, pos i64
    loc = emit_locals([(3, I32), (1, I64)])
    SP0, TMP, ERR, POS = 4, 5, 6, 7
    inst = b"".join(
        [
            # if fd == 0: nread=0; return 0
            local_get(0),
            bytes([0x45]),  # i32.eqz
            bytes([0x04, 0x40]),  # if
            local_get(3),
            i32_const(0),
            i32_store(),
            i32_const(0),
            bytes([0x0F]),  # return
            bytes([0x0B]),  # end if
            # tmp stack
            global_get(sp),
            local_set(SP0),
            local_get(SP0),
            i32_const(16),
            bytes([0x6B]),  # i32.sub
            local_set(TMP),
            local_get(TMP),
            global_set(sp),
            # err = fd_tell(fd, tmp)
            local_get(0),
            local_get(TMP),
            call(idx_tell),
            local_set(ERR),
            local_get(ERR),
            bytes([0x04, 0x40]),
            local_get(SP0),
            global_set(sp),
            local_get(ERR),
            bytes([0x0F]),
            bytes([0x0B]),
            local_get(TMP),
            i64_load(),
            local_set(POS),
            # err = fd_pread(fd, iovs, iovs_len, pos, nread)
            local_get(0),
            local_get(1),
            local_get(2),
            local_get(POS),
            local_get(3),
            call(idx_pread),
            local_set(ERR),
            local_get(ERR),
            bytes([0x04, 0x40]),
            local_get(SP0),
            global_set(sp),
            local_get(ERR),
            bytes([0x0F]),
            bytes([0x0B]),
            # err = fd_seek(fd, pos+nread, 0, tmp+8)
            local_get(0),
            local_get(POS),
            local_get(3),
            i32_load(),
            bytes([0xAD]),  # i64.extend_i32_u
            bytes([0x7C]),  # i64.add
            i32_const(0),
            local_get(TMP),
            i32_const(8),
            bytes([0x6A]),  # i32.add
            call(idx_seek),
            local_set(ERR),
            local_get(SP0),
            global_set(sp),
            local_get(ERR),
        ]
    )
    return finish(loc, inst)


def stub_fd_write(idx_tell: int, idx_pwrite: int, idx_seek: int, sp: int = 0) -> bytes:
    # params: fd, iovs, iovs_len, nwritten
    # locals: sp0, tmp, err, i, total  (i32) + pos (i64)
    loc = emit_locals([(5, I32), (1, I64)])
    SP0, TMP, ERR, I, TOTAL, POS = 4, 5, 6, 7, 8, 9
    # if fd==1 or fd==2: sum iov lens, store, return 0
    inst = b"".join(
        [
            local_get(0),
            i32_const(1),
            bytes([0x46]),  # i32.eq
            local_get(0),
            i32_const(2),
            bytes([0x46]),
            bytes([0x72]),  # i32.or
            bytes([0x04, 0x40]),
            # loop sum
            bytes([0x03, 0x40]),  # loop
            local_get(I),
            local_get(2),
            bytes([0x49]),  # i32.lt_u
            bytes([0x04, 0x40]),
            local_get(TOTAL),
            local_get(1),
            local_get(I),
            i32_const(3),
            bytes([0x74]),  # i32.shl  (i*8)
            i32_const(4),
            bytes([0x6A]),
            bytes([0x6A]),  # iovs + i*8 + 4
            i32_load(),
            bytes([0x6A]),
            local_set(TOTAL),
            local_get(I),
            i32_const(1),
            bytes([0x6A]),
            local_set(I),
            bytes([0x0C, 0x01]),  # br loop (label 1 = the loop, 0 is the if)
            bytes([0x0B]),  # end if
            bytes([0x0B]),  # end loop
            local_get(3),
            local_get(TOTAL),
            i32_store(),
            i32_const(0),
            bytes([0x0F]),
            bytes([0x0B]),  # end if stdout/err
            # file path: tell + pwrite + seek
            global_get(sp),
            local_set(SP0),
            local_get(SP0),
            i32_const(16),
            bytes([0x6B]),
            local_set(TMP),
            local_get(TMP),
            global_set(sp),
            local_get(0),
            local_get(TMP),
            call(idx_tell),
            local_set(ERR),
            local_get(ERR),
            bytes([0x04, 0x40]),
            local_get(SP0),
            global_set(sp),
            local_get(ERR),
            bytes([0x0F]),
            bytes([0x0B]),
            local_get(TMP),
            i64_load(),
            local_set(POS),
            local_get(0),
            local_get(1),
            local_get(2),
            local_get(POS),
            local_get(3),
            call(idx_pwrite),
            local_set(ERR),
            local_get(ERR),
            bytes([0x04, 0x40]),
            local_get(SP0),
            global_set(sp),
            local_get(ERR),
            bytes([0x0F]),
            bytes([0x0B]),
            local_get(0),
            local_get(POS),
            local_get(3),
            i32_load(),
            bytes([0xAD]),
            bytes([0x7C]),
            i32_const(0),
            local_get(TMP),
            i32_const(8),
            bytes([0x6A]),
            call(idx_seek),
            local_set(ERR),
            local_get(SP0),
            global_set(sp),
            local_get(ERR),
        ]
    )
    return finish(loc, inst)


def stub_poll() -> bytes:
    # params: in, out, nsub, nevents
    # locals: i, ev, base, tag, fd  (all i32)
    loc = emit_locals([(5, I32)])
    I, EV, BASE, TAG, FD = 4, 5, 6, 7, 8
    inst = b"".join(
        [
            bytes([0x03, 0x40]),  # loop
            local_get(I),
            local_get(2),
            bytes([0x49]),  # lt_u
            bytes([0x04, 0x40]),
            # base = in + i*48
            local_get(0),
            local_get(I),
            i32_const(48),
            bytes([0x6C]),  # i32.mul
            bytes([0x6A]),
            local_set(BASE),
            # tag = load8(base+8)
            local_get(BASE),
            i32_load8_u(offset=8),
            local_set(TAG),
            local_get(TAG),
            bytes([0x45]),  # eqz -> clock
            bytes([0x04, 0x40]),
            # write event
            local_get(1),
            local_get(BASE),
            i64_load(),
            i64_store(),
            local_get(1),
            i32_const(0),
            i32_store16(offset=8),
            local_get(1),
            i32_const(0),
            i32_store8(offset=10),
            local_get(1),
            i64_const(0),
            i64_store(offset=16),
            local_get(1),
            i32_const(0),
            i32_store16(offset=24),
            local_get(1),
            i32_const(32),
            bytes([0x6A]),
            local_set(1),  # out += 32  (mutating param)
            local_get(EV),
            i32_const(1),
            bytes([0x6A]),
            local_set(EV),
            bytes([0x05]),  # else
            local_get(BASE),
            i32_load(offset=16),
            local_set(FD),
            local_get(FD),
            i32_const(0),
            bytes([0x47]),  # ne
            bytes([0x04, 0x40]),
            local_get(1),
            local_get(BASE),
            i64_load(),
            i64_store(),
            local_get(1),
            i32_const(0),
            i32_store16(offset=8),
            local_get(1),
            local_get(TAG),
            i32_store8(offset=10),
            local_get(1),
            i64_const(0),
            i64_store(offset=16),
            local_get(1),
            i32_const(0),
            i32_store16(offset=24),
            local_get(1),
            i32_const(32),
            bytes([0x6A]),
            local_set(1),
            local_get(EV),
            i32_const(1),
            bytes([0x6A]),
            local_set(EV),
            bytes([0x0B]),  # end if fd!=0
            bytes([0x0B]),  # end if clock/else
            local_get(I),
            i32_const(1),
            bytes([0x6A]),
            local_set(I),
            bytes([0x0C, 0x01]),  # br loop
            bytes([0x0B]),  # end if i<nsub
            bytes([0x0B]),  # end loop
            local_get(3),
            local_get(EV),
            i32_store(),
            i32_const(0),
        ]
    )
    return finish(loc, inst)


def emit_section(sid: int, payload: bytes) -> bytes:
    return bytes([sid]) + enc_u(len(payload)) + payload


def emit_import_section(imps: list[dict]) -> bytes:
    payload = bytearray(enc_u(len(imps)))
    for im in imps:
        payload.extend(im["raw"])
    return emit_section(2, bytes(payload))


def emit_func_section(types: list[int]) -> bytes:
    payload = bytearray(enc_u(len(types)))
    for t in types:
        payload.extend(enc_u(t))
    return emit_section(3, bytes(payload))


def emit_code_section(bodies: list[bytes]) -> bytes:
    payload = bytearray(enc_u(len(bodies)))
    for b in bodies:
        payload.extend(enc_u(len(b)))
        payload.extend(b)
    return emit_section(10, bytes(payload))


def rewrite_elem(data: bytes, start: int, end: int, imap: list[int]) -> bytes:
    n, i = uleb_val(data, start)
    out = bytearray(enc_u(n))
    for _ in range(n):
        flags, i = uleb_val(data, i)
        if flags != 0:
            raise SystemExit(f"unsupported elem flags {flags}")
        out.extend(enc_u(flags))
        # offset expr until 0x0b — may contain no funcidx typically (i32.const)
        expr_s = i
        while data[i] != 0x0B:
            q = instr_end(data, i)
            if q < 0:
                raise SystemExit("bad elem offset expr")
            i = q
        i += 1  # end
        out.extend(rewrite_funcidx_in_expr(data, expr_s, i, imap))
        cnt, i = uleb_val(data, i)
        out.extend(enc_u(cnt))
        for _ in range(cnt):
            idx, i = uleb_val(data, i)
            out.extend(enc_u(imap[idx]))
    if i != end:
        raise SystemExit("elem overrun")
    return emit_section(9, bytes(out))


def rewrite_exports(data: bytes, start: int, end: int, imap: list[int]) -> bytes:
    n, i = uleb_val(data, start)
    out = bytearray(enc_u(n))
    for _ in range(n):
        nl, i = uleb_val(data, i)
        out.extend(enc_u(nl))
        out.extend(data[i : i + nl])
        i += nl
        kind = data[i]
        i += 1
        out.append(kind)
        idx, i = uleb_val(data, i)
        if kind == 0:
            idx = imap[idx]
        out.extend(enc_u(idx))
    if i != end:
        raise SystemExit("export overrun")
    return emit_section(7, bytes(out))


def rewrite_start(data: bytes, start: int, end: int, imap: list[int]) -> bytes:
    idx, i = uleb_val(data, start)
    if i != end:
        raise SystemExit("start overrun")
    return emit_section(8, enc_u(imap[idx]))


def build_imap(nimp: int, ndef: int, internalized_old: list[int]) -> list[int]:
    """old funcidx -> new funcidx. internalized imports become defined funcs
    placed immediately after remaining imports, in their original relative order.
    Original defined funcs keep their indices.
    """
    k = len(internalized_old)
    intern_set = set(internalized_old)
    remain = [i for i in range(nimp) if i not in intern_set]
    assert len(remain) + k == nimp
    imap = [0] * (nimp + ndef)
    for new, old in enumerate(remain):
        imap[old] = new
    for new_off, old in enumerate(internalized_old):
        imap[old] = len(remain) + new_off
    for d in range(ndef):
        imap[nimp + d] = nimp + d  # unchanged
    return imap



DEFAULT_ENV = b"PYTHONHASHSEED=0\0"  # 17 bytes; 1 var. Avoids random_get at init.


def stub_environ_sizes():
    inst = (
        local_get(0) + i32_const(1) + i32_store()
        + local_get(1) + i32_const(len(DEFAULT_ENV)) + i32_store()
        + i32_const(0)
    )
    return finish(emit_locals([]), inst)


def stub_environ_get():
    # copy DEFAULT_ENV to buf (local 1); environ[0] = buf
    def store_bytes(addr_local, blob):
        out = bytearray()
        i = 0
        while i + 4 <= len(blob):
            word = int.from_bytes(blob[i:i+4], "little")
            out += local_get(addr_local)
            if i:
                out += i32_const(i)
                out += bytes([0x6A])
            out += i32_const(word)
            out += i32_store()
            i += 4
        while i < len(blob):
            out += local_get(addr_local)
            if i:
                out += i32_const(i)
                out += bytes([0x6A])
            out += i32_const(blob[i])
            out += i32_store8()
            i += 1
        return bytes(out)
    inst = (
        store_bytes(1, DEFAULT_ENV)
        + local_get(0) + local_get(1) + i32_store()
        + i32_const(0)
    )
    return finish(emit_locals([]), inst)




ARGS_IMPL = Path(__file__).resolve().parent / "args_impl.wasm"
# Overridden at runtime if the tool is invoked from another cwd; default next to this file.


def parse_types(data: bytes, start: int, end: int) -> list[bytes]:
    n, i = uleb_val(data, start)
    sigs = []
    for _ in range(n):
        s = i
        if data[i] != 0x60:
            raise SystemExit("bad type form")
        i += 1
        npc, i = uleb_val(data, i)
        i += npc
        nrc, i = uleb_val(data, i)
        i += nrc
        sigs.append(data[s:i])
    if i != end:
        raise SystemExit("type section overrun")
    return sigs


def load_args_impl(path: str):
    data = open(path, "rb").read()
    secs = sections(data)
    byid = {}
    for sid, s, e, hs in secs:
        byid.setdefault(sid, []).append((s, e, hs))
    sigs = parse_types(data, *byid[1][0][:2])
    imps = parse_imports(data, *byid[2][0][:2])
    ftypes = parse_func_section(data, *byid[3][0][:2])
    bodies = parse_code_section(data, *byid[10][0][:2])
    # exports
    ex_s, ex_e, _ = byid[7][0]
    n, i = uleb_val(data, ex_s)
    exports = {}
    for _ in range(n):
        nl, i = uleb_val(data, i)
        name = data[i:i+nl].decode(); i += nl
        kind = data[i]; i += 1
        idx, i = uleb_val(data, i)
        if kind == 0:
            exports[name] = idx
    return {"data": data, "sigs": sigs, "imps": imps, "ftypes": ftypes, "bodies": bodies, "exports": exports, "nimp": len(imps)}


def remap_stub_body(body: bytes, fmap: list[int]) -> bytes:
    return rewrite_body(body, fmap)


def intern_with_args_impl(intern_names, intern_types, stub_bodies, helpers, n_remain, n_intern, ndef, py_sigs):
    """Replace args/environ stub bodies with args_impl.wasm, append its helpers.

    Returns (intern_types, stub_bodies, extra_types_payload_bytes_or_None, extra_func_types, extra_bodies, py_sigs_extended)
    """
    impl_path = os.environ.get("LPY_ARGS_IMPL", str(ARGS_IMPL))
    impl = load_args_impl(impl_path)
    # Map stub func indices: imports 0..nimp-1, defined 0.. as nimp+k
    nimp = impl["nimp"]
    ndef_impl = len(impl["bodies"])
    # python helper base
    helper_base = n_remain + n_intern + ndef  # first extra helper's python funcidx
    # which defined funcs of impl are helpers (not in the 4 exports)
    export_idxs = set(impl["exports"].values())
    helper_defs = [i for i in range(ndef_impl) if (nimp + i) not in export_idxs]
    # fmap for stub module: length nimp+ndef_impl
    fmap = [0] * (nimp + ndef_impl)
    for im in impl["imps"]:
        if im["name"] not in helpers:
            raise SystemExit(f"args_impl import {im['name']} not in python helpers")
        fmap[im["i"]] = helpers[im["name"]]
    # assign python indices to helpers in helper_defs order
    extra_func_types = []
    extra_bodies = []
    py_sigs = list(py_sigs)
    def intern_type(sig: bytes) -> int:
        try:
            return py_sigs.index(sig)
        except ValueError:
            py_sigs.append(sig)
            return len(py_sigs) - 1
    for k, di in enumerate(helper_defs):
        fmap[nimp + di] = helper_base + k
        extra_func_types.append(intern_type(impl["sigs"][impl["ftypes"][di]]))
        extra_bodies.append(None)  # fill after fmap complete
    # exports in stub: map to... they won't appear as call targets from helpers? load_argv is a helper that is called from exports. Exports are not called from helpers.
    # If any helper called an export, we'd need those too. They don't.
    for name, idx in impl["exports"].items():
        fmap[idx] = 0  # placeholder, unused if nothing calls them
    # rewrite helper bodies now that fmap is complete
    for k, di in enumerate(helper_defs):
        extra_bodies[k] = remap_stub_body(impl["bodies"][di], fmap)
    # replace the 4 intern stub bodies
    name_to_body = {}
    for name, idx in impl["exports"].items():
        di = idx - nimp
        name_to_body[name] = remap_stub_body(impl["bodies"][di], fmap)
    new_stub_bodies = []
    new_intern_types = list(intern_types)
    for i, nm in enumerate(intern_names):
        if nm in name_to_body:
            new_stub_bodies.append(name_to_body[nm])
        else:
            new_stub_bodies.append(stub_bodies[i])
    return new_intern_types, new_stub_bodies, extra_func_types, extra_bodies, py_sigs


def make_stub(name: str, helpers: dict[str, int]) -> bytes:
    if name == "environ_sizes_get":
        return stub_environ_sizes()
    if name == "environ_get":
        return stub_environ_get()
    if name == "args_sizes_get":
        return stub_zero_sizes()
    if name in ("args_get", "sched_yield"):
        return stub_const0()
    if name in ("random_get", "sock_accept", "sock_recv", "sock_send", "sock_shutdown"):
        return stub_unreachable()
    if name == "proc_exit":
        return stub_proc_exit()
    if name == "fd_read":
        return stub_fd_read(helpers["fd_tell"], helpers["fd_pread"], helpers["fd_seek"])
    if name == "fd_write":
        return stub_fd_write(helpers["fd_tell"], helpers["fd_pwrite"], helpers["fd_seek"])
    if name == "poll_oneoff":
        return stub_poll()
    raise SystemExit(f"no stub for {name}")


KEEP_CUSTOM = {b"producers", b"target_features"}


def narrow(data: bytes) -> bytes:
    secs = sections(data)
    byid: dict[int, list] = {}
    customs = []
    for sid, s, e, hs in secs:
        if sid == 0:
            nlen, j = uleb_val(data, s)
            name = data[j : j + nlen]
            customs.append((s, e, name))
        else:
            byid.setdefault(sid, []).append((s, e, hs))

    imp_s, imp_e, _ = byid[2][0]
    imps = parse_imports(data, imp_s, imp_e)
    nimp = len(imps)
    func_s, func_e, _ = byid[3][0]
    def_types = parse_func_section(data, func_s, func_e)
    ndef = len(def_types)
    code_s, code_e, _ = byid[10][0]
    def_bodies = parse_code_section(data, code_s, code_e)
    if len(def_bodies) != ndef:
        raise SystemExit("func/code count mismatch")

    intern_old = []
    intern_names = []
    intern_types = []
    remain = []
    want = set(INTERNALIZE)
    seen = set()
    for im in imps:
        if im["module"] == HOST and im["name"] in want:
            intern_old.append(im["i"])
            intern_names.append(im["name"])
            intern_types.append(im["type"])
            seen.add(im["name"])
        else:
            remain.append(im)
    missing = want - seen
    if missing:
        # allowed: names not in this module (e.g. sock_recv_from)
        pass

    imap = build_imap(nimp, ndef, intern_old)
    helpers = {}
    for im in imps:
        if im["name"] in HELPERS and im["module"] == HOST:
            helpers[im["name"]] = imap[im["i"]]
    for h in HELPERS:
        if h not in helpers:
            raise SystemExit(f"missing helper import {h}")

    stub_bodies = [make_stub(nm, helpers) for nm in intern_names]

    # rewrite original defined bodies
    new_def_bodies = [rewrite_body(b, imap) for b in def_bodies]

    t_s, t_e, t_hs = byid[1][0]
    py_sigs = parse_types(data, t_s, t_e)
    intern_types, stub_bodies, extra_ft, extra_bodies, py_sigs = intern_with_args_impl(
        intern_names, intern_types, stub_bodies, helpers, len(remain), len(intern_names), ndef, py_sigs)

    out = bytearray(b"\x00asm\x01\x00\x00\x00")
    # type section: original plus any signatures helpers need
    type_payload = enc_u(len(py_sigs)) + b"".join(py_sigs)
    out.extend(emit_section(1, type_payload))
    out.extend(emit_import_section(remain))
    out.extend(emit_func_section(intern_types + def_types + extra_ft))
    # table, memory, global — copy
    for sid in (4, 5, 6):
        if sid in byid:
            s, e, hs = byid[sid][0]
            out.extend(data[hs:e])
    if 7 in byid:
        s, e, _ = byid[7][0]
        out.extend(rewrite_exports(data, s, e, imap))
    if 8 in byid:
        s, e, _ = byid[8][0]
        out.extend(rewrite_start(data, s, e, imap))
    if 9 in byid:
        s, e, _ = byid[9][0]
        out.extend(rewrite_elem(data, s, e, imap))
    out.extend(emit_code_section(stub_bodies + new_def_bodies + extra_bodies))
    if 11 in byid:
        s, e, hs = byid[11][0]
        out.extend(data[hs:e])
    # custom: keep producers + target_features only (debug dropped; name
    # would need a full funcidx remap and is not required to run).
    for s, e, name in customs:
        if name in KEEP_CUSTOM:
            # rebuild section from payload
            payload = data[s:e]
            out.extend(emit_section(0, payload))
    return bytes(out)


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        sys.stderr.write("usage: narrow_python_wasm.py IN.wasm OUT.wasm\n")
        return 2
    inp, outp = argv[1], argv[2]
    data = open(inp, "rb").read()
    narrowed = narrow(data)
    open(outp, "wb").write(narrowed)
    sys.stderr.write(f"narrow_python_wasm: {len(data)} -> {len(narrowed)} bytes\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
