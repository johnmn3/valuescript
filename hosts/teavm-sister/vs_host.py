"""vs_host — the VS seat's embedder with the TeaVM sister instantiated INSIDE it: the one-thread binding of
docs/clojure-runtime/multi-bodied/TOPOLOGY.md. One process, one wasmtime engine: the VS program (the primary) and the
sister image (sister.py's embedder), one shared Eve domain (the same files, mapped into the VS program's linear memory
and into the sister's region windows), and ONE pump: the VS program's own await.

The VS program reaches its host only through vs-eve-host's doorbell (vs/hosts/eve-mmap/NOTES.md: the last wasm page,
announced as VS_EVE_DOORBELL; the program claims it, writes an op, sets state 1 and waits; the host answers, state 2).
This host serves the doorbell ops vs.eve-disk uses — MAP, EXTEND, SIZE, UNMAP, PING, SYNC — exactly as vs-eve-host.c
does (MAP_SHARED | MAP_FIXED over the window), and one op more:

  14 PUMP   one turn of the co-hosted sister (route2.body's one-thread role "sister": the first entry is its boot turn,
            every later one a serve turn) — the sister is booted lazily, by the first escalation (Phase 4's :load :lazy)

The VS program runs on the main thread; the doorbell is served on one host thread, which owns the sister's store. While
the program waits on the doorbell the sister runs; while the sister runs the program waits (strict alternation: no
write of either races the other's).

  python3 vs_host.py --sister <image.wasm> --sister-body EDN --eve-root DIR [--env N=V]... [--dir H::G]... program.wasm
"""

import ctypes
import mmap as _mmap
import os
import struct
import sys
import threading
import time

import wasmtime as w
from wasmtime import _ffi as ffi

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sister as sistermod  # noqa: E402

PAGES_MAX = 32768
DOORBELL = 0x7FFF0000
SLAB_CEILING = 0x7FF10000
DB_STATE, DB_OP, DB_ADDR, DB_FLAGS, DB_LEN, DB_MIN, DB_RESULT, DB_SIZE, DB_PATHLEN, DB_VERSION, DB_PATH = \
    0, 4, 8, 12, 16, 24, 32, 40, 48, 52, 64
OP_MAP, OP_EXTEND, OP_SIZE, OP_UNMAP, OP_PING, OP_SYNC, OP_PUMP = 1, 2, 3, 4, 5, 10, 14
EINVAL, ENOENT, EACCES, EEXIST, EFBIG, ENOSYS = 22, 2, 13, 17, 27, 38

libc = ctypes.CDLL(None, use_errno=True)
libc.mmap.restype = ctypes.c_void_p
libc.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_long]
libc.msync.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]
MAP_FIXED, MS_SYNC = 0x10, 4


def say(*xs):
    print("VS-HOST", *xs, file=sys.stderr, flush=True)


class Doorbell:
    def __init__(self, base, roots, pump):
        self.base = base
        self.roots = [os.path.realpath(r) for r in roots]
        self.maps = {}   # addr -> (len, fd)
        self.pump = pump
        self.stop = False
        self.pumps = 0

    def i32(self, off):
        return ctypes.c_int32.from_address(self.base + DOORBELL + off).value

    def set32(self, off, v):
        ctypes.c_int32.from_address(self.base + DOORBELL + off).value = v

    def i64(self, off):
        return ctypes.c_int64.from_address(self.base + DOORBELL + off).value

    def set64(self, off, v):
        ctypes.c_int64.from_address(self.base + DOORBELL + off).value = v

    def allowed(self, p):
        if not p.startswith("/") or "/../" in p or p.endswith("/.."):
            return False
        return any(p == r or p.startswith(r.rstrip("/") + "/") for r in self.roots)

    def op_map(self, addr, ln, mn, create, path):
        if not self.allowed(path):
            return EACCES, -1
        if addr % 65536 or ln == 0 or ln % 65536 or addr + ln > SLAB_CEILING:
            return EINVAL, -1
        if addr in self.maps:
            return EEXIST, -1
        try:
            fd = os.open(path, os.O_RDWR | os.O_CLOEXEC | (os.O_CREAT if create else 0), 0o644)
        except OSError as e:
            return e.errno, -1
        if mn and os.fstat(fd).st_size < mn:
            os.posix_fallocate(fd, 0, mn)
        p = libc.mmap(self.base + addr, ln, _mmap.PROT_READ | _mmap.PROT_WRITE, _mmap.MAP_SHARED | MAP_FIXED, fd, 0)
        if p in (None, ctypes.c_void_p(-1).value):
            e = ctypes.get_errno()
            os.close(fd)
            return e, -1
        self.maps[addr] = (ln, fd)
        return 0, os.fstat(fd).st_size

    def serve(self):
        op = self.i32(DB_OP)
        addr = self.i32(DB_ADDR) & 0xFFFFFFFF
        e, size = 0, -1
        if op == OP_MAP:
            n = self.i32(DB_PATHLEN)
            path = ctypes.string_at(self.base + DOORBELL + DB_PATH, n).decode("utf-8")
            e, size = self.op_map(addr, self.i64(DB_LEN), self.i64(DB_MIN), self.i32(DB_FLAGS) & 1, path)
        elif op in (OP_EXTEND, OP_SIZE, OP_SYNC):
            m = self.maps.get(addr)
            if m is None:
                e = ENOENT
            elif op == OP_EXTEND:
                want = self.i64(DB_LEN)
                if want > m[0]:
                    e = EFBIG
                else:
                    if os.fstat(m[1]).st_size < want:
                        os.posix_fallocate(m[1], 0, want)
                    size = os.fstat(m[1]).st_size
            elif op == OP_SIZE:
                size = os.fstat(m[1]).st_size
            else:
                libc.msync(self.base + addr, m[0], MS_SYNC)
                size = os.fstat(m[1]).st_size
        elif op == OP_UNMAP:
            m = self.maps.pop(addr, None)
            if m is None:
                e = ENOENT
            else:
                libc.mmap(self.base + addr, m[0], _mmap.PROT_READ | _mmap.PROT_WRITE,
                          _mmap.MAP_PRIVATE | _mmap.MAP_ANONYMOUS | MAP_FIXED, -1, 0)
                os.close(m[1])
        elif op == OP_PING:
            pass
        elif op == OP_PUMP:
            self.pumps += 1
            try:
                size = self.pump()
            except Exception as ex:  # noqa: BLE001
                say("PUMP failed:", type(ex).__name__, str(ex)[:500])
                e = EINVAL
        else:
            e = ENOSYS
        self.set64(DB_SIZE, size)
        self.set32(DB_RESULT, e)
        self.set32(DB_STATE, 2)

    def run(self):
        nap = 20e-6
        while not self.stop:
            if self.i32(DB_STATE) == 1:
                self.serve()
                nap = 20e-6
                continue
            time.sleep(nap)
            if nap < 1e-3:
                nap *= 2


def main(argv):
    opts = {"--sister": None, "--sister-body": "", "--eve-root": [], "--env": [], "--dir": []}
    i = 0
    while i < len(argv) and argv[i].startswith("--"):
        k = argv[i]
        if isinstance(opts.get(k), list):
            opts[k].append(argv[i + 1])
        else:
            opts[k] = argv[i + 1]
        i += 2
    prog = argv[i]
    args = argv[i:]

    # the VS program's engine: vs-eve-host's knobs (threads, shared memory, exceptions, a 64 MiB wasm stack)
    c = w.Config()
    c.wasm_threads = True
    ffi.wasmtime_config_shared_memory_set(c.ptr(), True)
    c.wasm_exceptions = True
    ffi.wasmtime_config_async_stack_size_set(c.ptr(), 67108864 + 2097152)
    c.max_wasm_stack = 67108864
    eng = w.Engine(c)
    store = w.Store(eng)
    t0 = time.time()
    mod = w.Module.from_file(eng, prog)
    say("program compiled in %.1fs" % (time.time() - t0))

    # the sister: its own engine (GC), its own store, owned by the doorbell thread; instantiated here, booted lazily
    sis = sistermod.Sister(os.path.abspath(opts["--sister"]), body_text=opts["--sister-body"],
                           file_root=os.path.realpath(opts["--eve-root"][0]))
    sis.load()
    sis.link()
    say("sister instantiated inside the VS seat's process (not booted: the first escalation boots it)")
    state = {"turn": 0}

    def pump():
        state["turn"] += 1
        sis.main([])
        return state["turn"]

    wasi = w.WasiConfig()
    wasi.argv = args
    env = [("VS_EVE_DOORBELL", str(DOORBELL))]
    for kv in opts["--env"]:
        k, v = kv.split("=", 1)
        env.append((k, v))
    wasi.env = env
    wasi.inherit_stdin()
    wasi.inherit_stdout()
    wasi.inherit_stderr()
    for d in opts["--dir"]:
        h, g = d.split("::", 1) if "::" in d else (d, d)
        wasi.preopen_dir(h, g)
    store.set_wasi(wasi)
    linker = w.Linker(eng)
    linker.define_wasi()
    inst = linker.instantiate(store, mod)
    ex = inst.exports(store)
    mem = ex["memory"]
    if isinstance(mem, w.SharedMemory):
        # the C API directly: wasmtime-py 45's SharedMemory.size / grow pass byref(ptr) where the API takes the pointer
        cur = ffi.wasmtime_sharedmemory_size(mem.ptr())
        if cur < PAGES_MAX:
            prev = ctypes.c_uint64()
            err = ffi.wasmtime_sharedmemory_grow(mem.ptr(), PAGES_MAX - cur, ctypes.byref(prev))
            if err:
                raise w.WasmtimeError._from_ptr(err)
        base = ctypes.cast(ffi.wasmtime_sharedmemory_data(mem.ptr()), ctypes.c_void_p).value
    else:
        cur = mem.size(store)
        if cur < PAGES_MAX:
            mem.grow(store, PAGES_MAX - cur)
        base = ctypes.cast(mem.data_ptr(store), ctypes.c_void_p).value
    say("memory: %d pages, base 0x%x" % (PAGES_MAX, base))
    db = Doorbell(base, opts["--eve-root"], pump)
    db.set32(DB_VERSION, 1)
    th = threading.Thread(target=db.run, daemon=True)
    th.start()
    rc = 0
    try:
        ex["_start"](store)
    except w.ExitTrap as e:
        rc = e.code
    except w.Trap as e:
        say("trap:", str(e)[:2000])
        rc = 134
    db.stop = True
    th.join(timeout=2)
    say("pumps served: %d; sister turns: %d" % (db.pumps, state["turn"]))
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
