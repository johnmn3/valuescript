#!/usr/bin/env python3
"""lpy_host — the host of a basilisp body on CPython for WASI (src/hosts/lpy: rebuild.sh builds it): it runs the guest command (wasmtime
over python.wasm, its stdin and stdout piped here, its stderr passed through) and serves the vs.host frames the guest's
eve adapters write (eve's adapters/region/vshost, adapters/journal-file/vshost; valuescript's src/vs/host.vs is the
wire's definition). Every other byte of the guest's stdout passes through to this process's stdout.

CPython for WASI has no ctypes, no mmap, no fcntl and no threads, so eve's region and journal lock cannot be made inside
the module. This host makes them on the module's behalf, the way adapters/region/ctypes makes them in-process: each
file region a MAP_SHARED mapping here, its atomics the system libatomic's (lock-free for 4 and 8 bytes on x86-64),
wait / notify the futex syscall, the journal's lock an fcntl POSIX lock on this host's own fd for the path. So the
guest's atomics are real atomics on the shared files, coherent with every other seat mapping the same domain
(vs-eve-host, a JVM or Python seat): the WASI body sits in the domain's Eve memory, not beside it.

  family region   open path size -> handle · load-i32/i64 h off · store-i32/i64 h off v · cas-i32/i64 h off exp des
                  (the witness) · add-i32/i64 h off delta (the old value) · xchg-i32 h off v · wait-i32 h off exp ms
                  ("ok" "not-equal" "timed-out"; ms null waits unbounded) · notify-i32 h off n (woken)
                  · read h off len (base64) · write h off b64 · sync h · sync-range h off len
  family journal  lock path · unlock path

Paths are the guest's; --path-map GUEST::HOST rewrites a guest prefix to a host one (the --dir mappings wasmtime was
given), so the host maps the same files the guest's WASI calls open.

  python3 src/hosts/lpy/lpy_host.py [--path-map GUEST::HOST]... -- <guest command…>
"""

import base64
import ctypes
import ctypes.util
import fcntl
import json
import mmap
import os
import subprocess
import sys

SEQ_CST = 5
FUTEX_WAIT, FUTEX_WAKE, SYS_FUTEX = 0, 1, 202
OPEN, CLOSE = b"\x1b_vshost ", b"\x1b\\"


def _fn(lib, name, args, res):
    f = getattr(lib, name)
    f.argtypes, f.restype = args, res
    return f


_atomic = ctypes.CDLL(ctypes.util.find_library("atomic") or "libatomic.so.1")
_libc = ctypes.CDLL(None, use_errno=True)
VP, I32, I64, INT = ctypes.c_void_p, ctypes.c_int32, ctypes.c_int64, ctypes.c_int
load4 = _fn(_atomic, "__atomic_load_4", [VP, INT], I32)
store4 = _fn(_atomic, "__atomic_store_4", [VP, I32, INT], None)
add4 = _fn(_atomic, "__atomic_fetch_add_4", [VP, I32, INT], I32)
xchg4 = _fn(_atomic, "__atomic_exchange_4", [VP, I32, INT], I32)
cas4 = _fn(_atomic, "__atomic_compare_exchange_4", [VP, VP, I32, INT, INT], ctypes.c_bool)
load8 = _fn(_atomic, "__atomic_load_8", [VP, INT], I64)
store8 = _fn(_atomic, "__atomic_store_8", [VP, I64, INT], None)
add8 = _fn(_atomic, "__atomic_fetch_add_8", [VP, I64, INT], I64)
cas8 = _fn(_atomic, "__atomic_compare_exchange_8", [VP, VP, I64, INT, INT], ctypes.c_bool)
syscall = _fn(_libc, "syscall", [ctypes.c_long, VP, INT, INT, VP, VP, INT], ctypes.c_long)


class Timespec(ctypes.Structure):
    _fields_ = [("tv_sec", ctypes.c_long), ("tv_nsec", ctypes.c_long)]


def s32(v):
    v &= 0xFFFFFFFF
    return v - (1 << 32) if v >= 1 << 31 else v


def s64(v):
    v &= 0xFFFFFFFFFFFFFFFF
    return v - (1 << 64) if v >= 1 << 63 else v


class Host:
    def __init__(self, path_map):
        self.path_map = path_map
        self.regions = []      # handle -> (mmap, keepalive, base, size)
        self.locks = {}        # host path -> fd

    def host_path(self, p):
        for g, h in self.path_map:
            if p == g or p.startswith(g.rstrip("/") + "/"):
                return h.rstrip("/") + p[len(g.rstrip("/")):]
        return p

    def at(self, h, off, n):
        mm, _, base, size = self.regions[h]
        if off < 0 or off + n > size:
            raise ValueError("offset %d (+%d) outside region %d of %d bytes" % (off, n, h, size))
        return base + off

    def region(self, verb, a):
        if verb == "open":
            path, size = self.host_path(a[0]), int(a[1])
            fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o644)
            try:
                if os.fstat(fd).st_size < size:
                    os.ftruncate(fd, size)
                mm = mmap.mmap(fd, size, flags=mmap.MAP_SHARED, prot=mmap.PROT_READ | mmap.PROT_WRITE)
            finally:
                os.close(fd)
            keep = ctypes.c_char.from_buffer(mm)
            self.regions.append((mm, keep, ctypes.addressof(keep), size))
            return len(self.regions) - 1
        h, off = int(a[0]), int(a[1]) if len(a) > 1 else 0
        if verb == "load-i32":
            return load4(self.at(h, off, 4), SEQ_CST)
        if verb == "store-i32":
            store4(self.at(h, off, 4), s32(a[2]), SEQ_CST)
            return None
        if verb == "cas-i32":
            e = I32(s32(a[2]))
            cas4(self.at(h, off, 4), ctypes.addressof(e), s32(a[3]), SEQ_CST, SEQ_CST)
            return e.value
        if verb == "add-i32":
            return add4(self.at(h, off, 4), s32(a[2]), SEQ_CST)
        if verb == "xchg-i32":
            return xchg4(self.at(h, off, 4), s32(a[2]), SEQ_CST)
        if verb == "load-i64":
            return load8(self.at(h, off, 8), SEQ_CST)
        if verb == "store-i64":
            store8(self.at(h, off, 8), s64(a[2]), SEQ_CST)
            return None
        if verb == "cas-i64":
            e = I64(s64(a[2]))
            cas8(self.at(h, off, 8), ctypes.addressof(e), s64(a[3]), SEQ_CST, SEQ_CST)
            return e.value
        if verb == "add-i64":
            return add8(self.at(h, off, 8), s64(a[2]), SEQ_CST)
        if verb == "wait-i32":
            addr, ms = self.at(h, off, 4), a[3]
            ts = None if ms is None else Timespec(int(ms) // 1000, (int(ms) % 1000) * 1000000)
            r = syscall(SYS_FUTEX, addr, FUTEX_WAIT, s32(a[2]), ctypes.byref(ts) if ts else None, None, 0)
            if r == 0:
                return "ok"
            return {11: "not-equal", 110: "timed-out"}.get(ctypes.get_errno(), "ok")
        if verb == "notify-i32":
            return syscall(SYS_FUTEX, self.at(h, off, 4), FUTEX_WAKE, int(a[2]), None, None, 0)
        if verb == "read":
            n = int(a[2])
            return base64.b64encode(ctypes.string_at(self.at(h, off, n), n)).decode("ascii")
        if verb == "write":
            b = base64.b64decode(a[2])
            ctypes.memmove(self.at(h, off, len(b)), b, len(b))
            return None
        if verb == "sync":
            self.regions[h][0].flush()
            return None
        if verb == "sync-range":
            page = mmap.PAGESIZE
            start = off - off % page
            self.regions[h][0].flush(start, off - start + int(a[2]))
            return None
        raise ValueError("no region verb " + verb)

    def journal(self, verb, a):
        path = self.host_path(a[0])
        if verb == "lock":
            fd = self.locks.get(path)
            if fd is None:
                fd = self.locks[path] = os.open(path, os.O_RDWR | os.O_CREAT, 0o644)
            fcntl.lockf(fd, fcntl.LOCK_EX)
            return None
        if verb == "unlock":
            fcntl.lockf(self.locks[path], fcntl.LOCK_UN)
            return None
        raise ValueError("no journal verb " + verb)

    def answer(self, frame):
        rid, family, verb, args = frame[0], frame[1], frame[2], frame[3:]
        try:
            if family == "region":
                v = self.region(verb, args)
            elif family == "journal":
                v = self.journal(verb, args)
            else:
                raise ValueError("no host serves op family :" + str(family))
            return {"t": "ans", "r": rid, "v": v}
        except Exception as e:  # the guest's op! raises it, naming the verb
            return {"t": "ans", "r": rid, "error": "%s: %s" % (type(e).__name__, e)}


def main(argv):
    path_map, i = [], 0
    while i < len(argv) and argv[i] != "--":
        if argv[i] == "--path-map":
            g, h = argv[i + 1].split("::", 1)
            path_map.append((g, h))
            i += 2
        else:
            sys.exit("lpy_host: unknown option " + argv[i])
    cmd = argv[i + 1:]
    if not cmd:
        sys.exit(__doc__)
    host = Host(path_map)
    p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    out, buf = sys.stdout.buffer, b""
    while True:
        chunk = os.read(p.stdout.fileno(), 65536)
        if not chunk:
            break
        buf += chunk
        while True:
            a = buf.find(OPEN)
            if a < 0:
                # pass through all but a tail that may begin a frame
                keep = next((k for k in range(min(len(OPEN) - 1, len(buf)), 0, -1) if OPEN.startswith(buf[-k:])), 0)
                out.write(buf[:len(buf) - keep])
                buf = buf[len(buf) - keep:]
                break
            z = buf.find(CLOSE, a + len(OPEN))
            if z < 0:
                out.write(buf[:a])
                buf = buf[a:]
                break
            out.write(buf[:a])
            ans = host.answer(json.loads(buf[a + len(OPEN):z]))
            buf = buf[z + len(CLOSE):]
            p.stdin.write((json.dumps(ans) + "\n").encode("ascii"))
            p.stdin.flush()
        out.flush()
    out.write(buf)
    out.flush()
    return p.wait()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
