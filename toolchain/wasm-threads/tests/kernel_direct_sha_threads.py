#!/usr/bin/env python3
"""L17 kernel-direct: the SHA-256 compression is thread-safe (tooling, not product code).

python `wasmtime` over kernel.wasm alone, one SHARED memory, one instance per OS thread -- what the mesh hosts do (wasm
globals are per instance, the slab is one). The kernel's streaming hash (sha256_stream_init / update / zeros / final over
a caller-supplied state block) and every block seal that rides it (a vec leaf's kept stream, eve.vs _vec_leaf_hash0, runs
one stream per slot of every linear conj) must give the digest of the bytes whatever the other threads are hashing.
sha256.vs's `sha_compress` wrote its message schedule into ONE band (SHA_W_BASE, slab header 4096..4351) that every
thread shares, while only the one-shot `sha256` took the workspace lock: two threads compressing at once overwrote each
other's schedule and one of them stored a wrong digest.

MEASURED on the mesh (2026-10-15, the landed c26 builder, `vs mesh`'s own pipeline, 2 workers): 3000 identical
`[3]` vectors built on workers held between 3 and 1,077 distinct root SHAs from run to run; a root's stored SHA differed
from the SHA of its own bytes (and so did its leaf's); l05-mf3-pmap-chunks-conveyed / -sync-conveyed printed
`[[3 true] [3 true] ...]` where `(distinct ...)` should have printed one pair.

  s1   stream: every thread hashes its own messages (chunked update, a zeros run, final) concurrently; each digest equals
       hashlib's over the same bytes. The count of wrong digests is the check (0 PASS).
  s2   seal: every thread builds one-element vectors and a 100-element vector by the linear conj (vec_conj_lin: one kept
       stream per slot) concurrently; every root SHA equals the single-thread build's.
  s3   control: one thread alone, the same work: no wrong digest (the harness itself is sound).

usage: kernel_direct_sha_threads.py [<kernel.wasm>] [--threads N] [--rounds N]
Prints PASS/FAIL per check and `KERNEL-SHA-THREADS: n/m PASS`; exit 0 only when every check passes."""
import ctypes, hashlib, os, sys, threading
import wasmtime as w
from wasmtime import _ffi as _ffi


def _as_extern(self):   # wasmtime-py 45.0.0 wraps a SharedMemory pointer twice (vs/term/hosts/wasmtime/vs-mesh)
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)


w.SharedMemory._as_extern = _as_extern

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))
ROOT_SHA_OFF = 80


def engine():
    c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
    return w.Engine(c)


class Thread:
    def __init__(self, eng, kmod, mem, tid):
        self.store = w.Store(eng)
        kl = w.Linker(eng); kl.define(self.store, "env", "memory", mem)
        self.k = kl.instantiate(self.store, kmod).exports(self.store)
        self.tid = tid

    def f(self, n, *a): return self.k[n](self.store, *a)


class World:
    def __init__(self, kpath, nthreads):
        self.eng = engine()
        self.kmod = w.Module.from_file(self.eng, kpath)
        self.mem = w.SharedMemory(self.eng, w.MemoryType(w.Limits(2048, 32768), shared=True))
        # every instance first (instantiation re-runs the kernel's active data segments into the shared memory)
        self.t = [Thread(self.eng, self.kmod, self.mem, i) for i in range(nthreads)]
        self.base = ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
        for i in range(32): ctypes.c_uint8.from_address(self.base + 592 + i).value = os.urandom(1)[0]   # the slab's salt
        for t in self.t[1:]:                                   # worker ids >= 1 (main stays 0), as the mesh hosts stamp them
            t.f("vec_set_current_thread_id", t.tid)
            t.f("alloc_set_current_thread_id", t.tid + 1)

    def box(self, t, v):
        b = t.f("alloc_block", 3); assert b > 0, b
        t.f("eve_int32_cid", b); ctypes.c_int32.from_address(self.base + b + 16).value = v
        return b

    def sha_of(self, root): return ctypes.string_at(self.base + root + ROOT_SHA_OFF, 32)


def stream_digest(W, t, data, chunk):
    """the kernel's streaming digest of `data` (update in `chunk`-byte pieces, then 48 zero bytes, then final), in
    blocks this thread allocates (the state, the message, the digest)"""
    st = t.f("alloc_block", 5); msg = t.f("alloc_block", 14); out = t.f("alloc_block", 3)
    ctypes.memmove(W.base + msg, data, len(data))
    t.f("sha256_stream_init", st)
    for i in range(0, len(data), chunk):
        t.f("sha256_stream_update", st, msg + i, min(chunk, len(data) - i))
    t.f("sha256_stream_zeros", st, 48)
    t.f("sha256_stream_final", st, out)
    d = ctypes.string_at(W.base + out, 32)
    for b in (st, msg, out): t.f("free_block_off", b)
    return d


def stream_work(W, t, rounds, bad, lock):
    wrong = 0
    for r in range(rounds):
        data = hashlib.sha256(bytes([t.tid, r & 255, r >> 8])).digest() * (200 + (r % 7) * 16)   # 6400..9600 B, per (thread, round)
        want = hashlib.sha256(data + bytes(48)).digest()
        if stream_digest(W, t, data, 1000 + 64 * (r % 5)) != want: wrong += 1
    with lock: bad.append(wrong)


def seal_work(W, t, rounds, ref1, ref100, bad, lock):
    wrong = 0
    pool = [W.box(t, 3)] + [W.box(t, i) for i in range(100)]
    for r in range(rounds):
        root = t.f("vec_create"); assert t.f("vec_conj_lin", root, pool[0]) == root
        if W.sha_of(root) != ref1: wrong += 1
        if r % 10 == 0:
            root = t.f("vec_create")
            for i in range(100): assert t.f("vec_conj_lin", root, pool[1 + i]) == root
            if W.sha_of(root) != ref100: wrong += 1
    with lock: bad.append(wrong)


def run_threads(fn, n):
    bad, lock = [], threading.Lock()
    ths = [threading.Thread(target=fn, args=(i, bad, lock)) for i in range(n)]
    for th in ths: th.start()
    for th in ths: th.join()
    return sum(bad)


results = []


def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)


def main():
    args = sys.argv[1:]

    def opt(flag, dflt):
        if flag in args:
            i = args.index(flag); v = args[i + 1]; del args[i:i + 2]; return v
        return dflt
    nthr = int(opt("--threads", "4")); rounds = int(opt("--rounds", "400"))
    kpath = args[0] if args else os.path.join(KDIR, "kernel.wasm")
    W = World(kpath, nthr)
    # single-thread references (main's instance, alone): the digest of `[3]` and of the vector 0..99
    t0 = W.t[0]
    pool = [W.box(t0, 3)] + [W.box(t0, i) for i in range(100)]
    r1 = t0.f("vec_create"); t0.f("vec_conj_lin", r1, pool[0]); ref1 = W.sha_of(r1)
    r100 = t0.f("vec_create")
    for i in range(100): t0.f("vec_conj_lin", r100, pool[1 + i])
    ref100 = W.sha_of(r100)
    # the control: one thread, the same work
    bad_s = []; stream_work(W, W.t[0], rounds, bad_s, threading.Lock())
    bad_c = []; seal_work(W, W.t[0], rounds, ref1, ref100, bad_c, threading.Lock())
    check("s3 control: one thread alone, the stream digests equal hashlib's and the sealed roots equal the reference's",
          sum(bad_s) == 0 and sum(bad_c) == 0, f"wrong stream {sum(bad_s)}, wrong seals {sum(bad_c)} of {rounds} rounds")
    wrong_s = run_threads(lambda i, bad, lock: stream_work(W, W.t[i], rounds, bad, lock), nthr)
    check(f"s1 stream: {nthr} threads hashing at once, every digest equals hashlib's", wrong_s == 0,
          f"{wrong_s} wrong digests of {nthr * rounds}")
    wrong_v = run_threads(lambda i, bad, lock: seal_work(W, W.t[i], rounds, ref1, ref100, bad, lock), nthr)
    check(f"s2 seal: {nthr} threads building vectors at once, every root SHA equals the single-thread build's",
          wrong_v == 0, f"{wrong_v} wrong root SHAs of {nthr * (rounds + rounds // 10)}")


if __name__ == "__main__":
    main()
    print(f"KERNEL-SHA-THREADS: {sum(results)}/{len(results)} PASS", flush=True)
    sys.exit(0 if results and all(results) else 1)
