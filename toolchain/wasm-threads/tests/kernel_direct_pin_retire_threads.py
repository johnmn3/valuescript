#!/usr/bin/env python3
"""L04 kernel-direct (port-direct), TWO REAL THREADS: a pinned reader never reads a RECLAIMED version (tooling, not product code).

ADAPTATION on adoption to main (collation, 2026-10-16): the writer's retire row is main's
`rt-atom-retire!`, not the unify line's `rt-atom-retire-owned!` (the owned-scan is a separate take,
not on main) — per adopt-kernel-takes. The fleet original's cas_loop export and WASI random_get
machinery are kept: kernel_direct_key_ring.py requires both.

python `wasmtime` over kernel.wasm + runtime.wasm + the program-runtime module (wat2wasm of program-runtime.wat), one SHARED memory, one
instance set per OS thread -- what the mesh hosts do (wasm globals are per instance, the slab is one). The rows are the REAL ones the
eventually-linear array runs (core.vs prog-h-ea-aset / prog-h-ea-aget, L09 C11), step for step:

  writer  (prog-h-ea-aset, the persistent-version arm)   pin (rt-epoch-pin) -> old = rt-atom-peek -> the chunk of old (the map's key 0)
          -> chunk' = rt-passoc chunk j v -> nv = rt-passoc old 0 chunk' -> kcas (the won CAS: the hold ledger, the epoch advance)
          -> rt-atom-retire! old nv (main's retire row; see ADAPTATION note above) -> unpin
  reader  (prog-h-ea-aget)   pin -> root = rt-atom-peek -> the chunk of root -> rt-aget1 chunk j -> unpin

The array is ONE chunk (32 elements; the version map {BK -> block, 0 -> chunk}), no clone, no relinearization, no map growth -- the L17
mesh unit's round 2 shape (a bare pinned `(aget a i)` against `aset`: 4..665 non-numbers in 200-600k reads, 6 of 6 runs). The writer's
element at index i in round r is the number r (so a read of i is an integer in [0, rounds] and, per index, never below an earlier read
of the SAME reader): a read that is not a number, or is below an earlier one, read a reclaimed block's bytes.

  p1   control: ONE thread plays writer and reader in turn (reader pinned, then a burst of writer asets, then the reader reads): the pinned
       version is still whole after retires and sweeps -- the retire/pin protocol, alone
  p2   two real threads (writer + N readers), tight readers: each reader pins, peeks (the row rt-atom-peek) and reads at once, in a loop
  p3   the same with STALLED readers: the pin held for a spin loop between the peek and the read -- the protocol's whole promise
  p4/p5 the same two, but the reader peeks STRICTLY (atom_deref retried until it answers 1) instead of through rt-atom-peek

MEASURED, kernel 5b02d41d (the c27 landing's): p1 PASS; p2/p3 RED (1-2 bad reads in 400-12,000, a `nil` where an int box was stored: the
reader's ROOT is not any version the writer made -- the post-mortem finds it in none of the writer's logged old/new roots -- it is the stale
+16 of an unzeroed staging block: katom_now drops atom_deref's answer, and atom_deref answers 0 and writes nothing after 64 tries, a WIP
spin counting one); p4/p5 PASS (6,053,379 and 1,045,815 reads against 48,000 retiring asets, 20,112 / 29,888 timeouts retried). So the pin /
retire / sweep protocol is sound and the defect is the unchecked deref. After atom.vs ATOM_DEREF_RETRY_CAP 64 -> 2^30 all five PASS.

usage: kernel_direct_pin_retire_threads.py [<kernel.wasm> <runtime.wasm> <program-runtime.wasm>] [--rounds N] [--readers N] [--only p1,p2,p3,p4,p5]
Prints PASS/FAIL per check and `PIN-RETIRE-THREADS: n/m PASS`; exit 0 only when every check passes.
(the program-runtime module: `wat2wasm --enable-threads --enable-exceptions --enable-multi-memory vs/src/vs/kernel/wasm/program-runtime.wat -o <out.wasm>`;
with no paths the harness builds it into a temp file itself)"""
import ctypes, os, random, subprocess, sys, tempfile, threading, time
import wasmtime as w
from wasmtime import _ffi as _ffi


def _as_extern(self):   # wasmtime-py 45.0.0 wraps a SharedMemory pointer twice (vs/term/hosts/wasmtime/vs-mesh)
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)


w.SharedMemory._as_extern = _as_extern

sys.setswitchinterval(1e-5)    # a wasm call releases the GIL; a Python-level loop convoys behind the other threads at the default 5 ms interval (measured ~200 reads/s); the hot loops are the wasm DRIVER_WAT below

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))
N = 32                                     # one chunk
BK_VALUE = 7777777                         # the key the version map holds the block under (core.vs :vs--ea-b)

DRIVER_WAT = r"""
(module
  (import "env" "memory" (memory 4096 32768 shared))
  (import "d" "pin"      (func $pin (result i32)))
  (import "d" "unpin"    (func $unpin (param i32) (result i32)))
  (import "d" "peek"     (func $peek (param i32) (result i32)))
  (import "d" "passoc"   (func $passoc (param i32 i32 i32) (result i32)))
  (import "d" "aget1"    (func $aget1 (param i32 i32) (result i32)))
  (import "d" "kcas"     (func $kcas (param i32 i32 i32) (result i32)))
  (import "d" "retire"   (func $retire (param i32 i32 i32) (result i32)))
  (import "d" "box"      (func $box (param i32) (result i32)))
  (import "d" "get"      (func $get (param i32 i32) (result i32)))
  (import "d" "tkn"      (func $tkn (param f64) (result i32)))
  (import "d" "free"     (func $free (param i32) (result i32)))
  (import "d" "epoch"    (func $epoch (result i32)))
  (import "d" "minsafe"  (func $minsafe (result i32)))
  (import "d" "sweep"    (func $sweep (result i32)))
  (import "d" "deref"    (func $deref (param i32 i32) (result i32)))

  ;; the chunk of a version root: the map's value under key 0 (the key block the rows mint, freed after)
  (func $chunk (param $root i32) (result i32)
    (local $k i32) (local $c i32)
    (local.set $k (call $tkn (f64.const 0)))
    (local.set $c (call $get (local.get $root) (local.get $k)))
    (drop (call $free (local.get $k)))
    (local.get $c))

  ;; prog-h-ea-aset, the persistent-version arm: pin, peek, path copy of one chunk and of the map, kcas, owned retire, unpin
  (func $aset (param $a i32) (param $j i32) (param $v i32) (param $logp i32)
    (local $e i32) (local $old i32) (local $nc i32) (local $nv i32) (local $res i32) (local $oc i32)
    (loop $retry
      (local.set $e (call $pin))
      (local.set $old (call $peek (local.get $a)))
      (local.set $oc (call $chunk (local.get $old)))
      (local.set $nc (call $passoc (local.get $oc) (call $box (local.get $j)) (call $box (local.get $v))))
      (local.set $nv (call $passoc (local.get $old) (call $box (i32.const 0)) (local.get $nc)))
      (local.set $res (call $kcas (local.get $a) (local.get $old) (local.get $nv)))
      (if (i32.eq (i32.load offset=16 (local.get $res)) (i32.const 1))
        (then (i32.store offset=4 (local.get $logp) (local.get $old)) (i32.store offset=8 (local.get $logp) (local.get $oc))
              (i32.store offset=12 (local.get $logp) (local.get $nv)) (i32.store offset=16 (local.get $logp) (local.get $nc))
              (i32.store offset=20 (local.get $logp) (call $epoch))                       ;; the epoch at the CAS-won point (before the retire)
              (drop (call $retire (local.get $a) (local.get $old) (local.get $nv)))
              (i32.store offset=24 (local.get $logp) (call $epoch))                       ;; the epoch after the retire and its sweep
              (drop (call $unpin (local.get $e)))
              (return)))
      (drop (call $unpin (local.get $e)))
      (br $retry)))

  ;; n won CASes of the atom between two version roots x and y, in wasm (no Python between them): the row kcas
  (func (export "cas_loop") (param $a i32) (param $x i32) (param $y i32) (param $n i32)
    (local $t i32)
    (loop $l
      (drop (call $kcas (local.get $a) (local.get $x) (local.get $y)))
      (local.set $t (local.get $x)) (local.set $x (local.get $y)) (local.set $y (local.get $t))
      (local.set $n (i32.sub (local.get $n) (i32.const 1)))
      (br_if $l (local.get $n))))

  ;; the writer: `rounds` sweeps of the n elements, element j := round; ctl+0 := 1 at the end (the readers stop)
  (func (export "writer_loop") (param $a i32) (param $rounds i32) (param $n i32) (param $ctl i32) (param $log i32)
    (local $r i32) (local $j i32) (local $seq i32) (local $lp i32)
    (local.set $r (i32.const 1))
    (block $out (loop $rl
      (local.set $j (i32.const 0))
      (loop $jl
        (br_if $out (i32.atomic.load offset=4 (local.get $ctl)))                      ;; a reader found a bad read: stop, leave the memory as it is
        (local.set $lp (i32.add (local.get $log) (i32.shl (i32.and (local.get $seq) (i32.const 255)) (i32.const 5))))
        (i32.store (local.get $lp) (local.get $seq))
        (call $aset (local.get $a) (local.get $j) (local.get $r) (local.get $lp))
        (local.set $seq (i32.add (local.get $seq) (i32.const 1)))
        (i32.atomic.store offset=8 (local.get $ctl) (i32.add (i32.atomic.load offset=8 (local.get $ctl)) (i32.const 1)))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $jl (i32.lt_u (local.get $j) (local.get $n))))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (br_if $rl (i32.le_u (local.get $r) (local.get $rounds)))))
    (i32.atomic.store (local.get $ctl) (i32.const 1)))

  ;; a reader: pin, peek, (spin `delay` iterations holding the pin), the chunk, element j, unpin; the element must be an int box
  ;; of a value <= maxval. ctl+0 the stop flag (the writer's); res+4 bad reads, res+56 reads, res+16.. the first bad read's evidence
  (func (export "reader_loop") (param $a i32) (param $ctl i32) (param $res i32) (param $delay i32) (param $maxval i32) (param $seed i32) (param $stage i32)
    (local $e i32) (local $root i32) (local $c i32) (local $x i32) (local $j i32) (local $i i32) (local $ok i32) (local $reads i32) (local $kb i32)
    (local.set $reads (i32.const 0))
    (block $done
      (loop $again
        (br_if $done (i32.or (i32.atomic.load (local.get $ctl)) (i32.atomic.load offset=4 (local.get $ctl))))
        (local.set $seed (i32.add (i32.mul (local.get $seed) (i32.const 1103515245)) (i32.const 12345)))
        (local.set $j (i32.and (i32.shr_u (local.get $seed) (i32.const 16)) (i32.const 31)))
        (local.set $e (call $pin))
        (if (i32.eqz (local.get $stage))
          (then (local.set $root (call $peek (local.get $a))))                         ;; the row: rt-atom-peek (katom_now: the deref's result DROPPED)
          (else                                                                        ;; the strict peek: atom_deref until it reports a consistent snapshot
            (loop $dr
              (if (i32.eqz (call $deref (local.get $a) (local.get $stage)))
                (then (drop (i32.atomic.rmw.add offset=52 (local.get $res) (i32.const 1))) (br $dr))))
            (local.set $root (i32.load offset=16 (local.get $stage)))))
        (local.set $i (i32.const 0))
        (block $sd (loop $spin
          (br_if $sd (i32.ge_u (local.get $i) (local.get $delay)))
          (drop (i32.atomic.rmw.add offset=60 (local.get $res) (i32.const 1)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $spin)))
        (local.set $c (call $chunk (local.get $root)))
        (local.set $kb (call $box (local.get $j)))
        (local.set $x (call $aget1 (local.get $c) (local.get $kb)))
        (drop (call $free (local.get $kb)))                                              ;; the index box is the reader's own: freed, so a long run does not grow the slab
        (local.set $ok
          (i32.and (i32.ge_u (local.get $x) (i32.const 65536))
                   (i32.lt_u (i32.add (local.get $x) (i32.const 32)) (i32.shl (memory.size) (i32.const 16)))))   ;; inside the memory AS IT IS NOW (it grows)
        (if (local.get $ok)
          (then (local.set $ok
                  (i32.and (i32.and (i32.eq (i32.load (local.get $x)) (i32.const 0xd0d0d0d1))
                                    (i32.eq (i32.load offset=4 (local.get $x)) (i32.const 0xd0d0d0d0)))
                           (i32.le_u (i32.load offset=16 (local.get $x)) (local.get $maxval))))))
        (if (i32.eqz (local.get $ok))
          (then
            (drop (i32.atomic.rmw.add offset=4 (local.get $res) (i32.const 1)))
            (if (i32.eqz (i32.atomic.rmw.cmpxchg offset=48 (local.get $res) (i32.const 0) (i32.const 1)))
              (then
                (i32.atomic.store offset=4 (local.get $ctl) (i32.const 1))
                (i32.store offset=16 (local.get $res) (local.get $x))
                (i32.store offset=20 (local.get $res) (local.get $root))
                (i32.store offset=24 (local.get $res) (local.get $c))
                (i32.store offset=28 (local.get $res) (i32.load offset=16 (local.get $e)))   ;; the pin token
                (i32.store offset=32 (local.get $res) (call $epoch))
                (i32.store offset=36 (local.get $res) (call $minsafe))
                (i32.store offset=40 (local.get $res) (local.get $j))
                (i32.store offset=44 (local.get $res) (local.get $reads))))))
        (drop (call $unpin (local.get $e)))
        (local.set $reads (i32.add (local.get $reads) (i32.const 1)))
        (br $again)))
    (drop (i32.atomic.rmw.add offset=56 (local.get $res) (local.get $reads))))
)
"""


def engine():
    c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
    return w.Engine(c)


class Thread:
    """one OS thread's instance set over the shared memory: kernel, runtime, program-runtime (the stubs are never reached)"""
    def __init__(self, W, tid):
        self.W, self.tid = W, tid
        self.store = w.Store(W.eng)
        kx = self._inst(W.kmod, {})
        rx = self._inst(W.rmod, kx)
        prov = dict(kx); prov.update(rx)
        px = self._inst(W.pmod, prov)
        wrap = lambda ex: {n: self._call(f) for n, f in ex.items()}
        self.K, self.R, self.P = wrap(kx), wrap(rx), wrap(px)
        dx = self._inst(W.dmod, {"pin": px["prog:vs.core/rt-epoch-pin"], "unpin": px["prog:vs.core/rt-epoch-unpin"],
                                 "peek": px["prog:vs.core/rt-atom-peek"], "passoc": px["prog:vs.core/rt-passoc"],
                                 "aget1": px["prog:vs.core/rt-aget1"], "kcas": px["kcas"],
                                 "retire": px["prog:vs.core/rt-atom-retire!"], "box": rx["runtime_box_i32"],
                                 "get": rx["runtime_get"], "tkn": kx["tkn"], "free": kx["free_block_off"],
                                 "epoch": kx["retire_epoch_current"], "minsafe": kx["retire_min_safe_epoch"],
                                 # the sweep is THE TALLY's flush (atom-domain Phase 3 Unit B deleted the retired list's sweep)
                                 "sweep": kx["tally_flush"], "deref": kx["atom_deref"]})
        self.D = wrap(dx)                                     # the wasm driver: writer_loop / reader_loop run the rows in-wasm, no Python between steps

    def _wasm_random_get(self):
        d = tempfile.mkdtemp(prefix="pinret-rg-")
        open(os.path.join(d, "rg.wat"), "w").write("""(module (import "env" "memory" (memory 4096 32768 shared))
          (func (export "random_get") (param $b i32) (param $n i32) (result i32) (local $s i64) (local $i i32)
            (local.set $s (i64.const 0x9E3779B97F4A7C15))
            (loop $l (local.set $s (i64.xor (local.get $s) (i64.shl (local.get $s) (i64.const 13))))
                     (local.set $s (i64.xor (local.get $s) (i64.shr_u (local.get $s) (i64.const 7))))
                     (local.set $s (i64.xor (local.get $s) (i64.shl (local.get $s) (i64.const 17))))
                     (i64.store (i32.add (local.get $b) (local.get $i)) (local.get $s))
                     (local.set $i (i32.add (local.get $i) (i32.const 8)))
                     (br_if $l (i32.lt_u (local.get $i) (local.get $n))))
            (i32.const 0)))""")
        subprocess.check_call(["wat2wasm", "--enable-threads", os.path.join(d, "rg.wat"), "-o", os.path.join(d, "rg.wasm")])
        mod = w.Module.from_file(self.W.eng, os.path.join(d, "rg.wasm"))
        return w.Instance(self.store, mod, [self.W.mem]).exports(self.store)["random_get"]

    def _native_random_get(self):
        """wasmtime's own WASI random_get (the engine's native host call, the stock CLI's): wasmtime writes through its CALLER's
        `memory` export, which the program-runtime module does not have, so a two-line forwarder that exports the shared memory
        is the caller (D-OPT-4's per-swap rows)"""
        d = tempfile.mkdtemp(prefix="pinret-nrg-")
        open(os.path.join(d, "nrg.wat"), "w").write("""(module (import "env" "memory" (memory 4096 32768 shared))
          (import "wasi_snapshot_preview1" "random_get" (func $rg (param i32 i32) (result i32)))
          (export "memory" (memory 0))
          (func (export "random_get") (param i32 i32) (result i32) (call $rg (local.get 0) (local.get 1))))""")
        subprocess.check_call(["wat2wasm", "--enable-threads", os.path.join(d, "nrg.wat"), "-o", os.path.join(d, "nrg.wasm")])
        self.store.set_wasi(w.WasiConfig())
        lk = w.Linker(self.W.eng); lk.define_wasi()
        mod = w.Module.from_file(self.W.eng, os.path.join(d, "nrg.wasm"))
        return w.Instance(self.store, mod, [self.W.mem, lk.get(self.store, "wasi_snapshot_preview1", "random_get")]).exports(self.store)["random_get"]

    def _random_get(self, buf, n):
        self.W.random_calls = getattr(self.W, "random_calls", 0) + 1
        if getattr(self.W, "random_fail", False): return 28
        ctypes.memmove(self.W.base + buf, os.urandom(n), n); return 0

    def _fd_write(self, fd, iov, n, nw):
        base = self.W.base; out = b""
        for i in range(n):
            ptr = ctypes.c_uint32.from_address(base + iov + 8 * i).value; ln = ctypes.c_uint32.from_address(base + iov + 8 * i + 4).value
            out += ctypes.string_at(base + ptr, ln)
        self.W.fd_out.append((fd, out.decode("utf-8", "replace")))
        ctypes.c_uint32.from_address(base + nw).value = len(out)
        return 0

    def _call(self, f):
        st = self.store
        return lambda *x: f(st, *x)

    def _inst(self, mod, provided):
        a = []
        for im in mod.imports:
            if im.module == "env" and im.name == "memory": a.append(self.W.mem); continue
            if im.name in provided: a.append(provided[im.name]); continue
            if im.module == "wasi_snapshot_preview1" and im.name == "random_get" and os.environ.get("NATIVE_ENTROPY"):
                a.append(self._native_random_get()); continue               # wasmtime's own WASI random_get: the real host crossing
            if im.module == "wasi_snapshot_preview1" and im.name == "random_get" and os.environ.get("WASM_ENTROPY"):
                a.append(self._wasm_random_get()); continue                 # a wasm xorshift filler (no Python callback): measures the rows, not the host's entropy
            if im.module == "wasi_snapshot_preview1" and im.name == "random_get":   # host entropy (os.urandom); `W.random_fail` makes it answer an errno
                a.append(w.Func(self.store, im.type, self._random_get)); continue
            if im.module == "wasi_snapshot_preview1" and im.name == "fd_write":     # stderr/stdout lines a row writes before it traps, captured
                a.append(w.Func(self.store, im.type, self._fd_write)); continue
            def mk(name):
                def f(*x): raise RuntimeError("stub reached: %s.%s" % name)
                return f
            a.append(w.Func(self.store, im.type, mk((im.module, im.name))))
        i = w.Instance(self.store, mod, a)
        ex = i.exports(self.store)
        return {e.name: ex[e.name] for e in mod.exports}

    def pr(self, name): return self.P["prog:vs.core/" + name]


class World:
    def __init__(self, kpath, rpath, ppath, nthreads):
        self.eng = engine()
        self.kmod = w.Module.from_file(self.eng, kpath)
        self.rmod = w.Module.from_file(self.eng, rpath)
        self.pmod = w.Module.from_file(self.eng, ppath)
        d = tempfile.mkdtemp(prefix="pinret-drv-")
        open(os.path.join(d, "drv.wat"), "w").write(DRIVER_WAT)
        subprocess.check_call(["wat2wasm", "--enable-threads", "--enable-exceptions", "--enable-multi-memory", os.path.join(d, "drv.wat"), "-o", os.path.join(d, "drv.wasm")])
        self.dmod = w.Module.from_file(self.eng, os.path.join(d, "drv.wasm"))
        self.fd_out = []
        self.mem = w.SharedMemory(self.eng, w.MemoryType(w.Limits(4096, 32768), shared=True))
        # every instance first (instantiation re-runs the kernel's active data segments into the shared memory)
        self.t = [Thread(self, i) for i in range(nthreads)]
        self.base = ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
        for i in range(32): ctypes.c_uint8.from_address(self.base + 592 + i).value = os.urandom(1)[0]   # the slab's salt
        self.t[0].K["alloc_set_current_thread_id"](1)
        for t in self.t[1:]:                                   # worker ids >= 1 (main stays 0), as the mesh hosts stamp them
            t.K["vec_set_current_thread_id"](t.tid)
            t.K["alloc_set_current_thread_id"](t.tid + 1)

    def ld(self, o): return ctypes.c_int32.from_address(self.base + o).value
    def bytes_at(self, o, n): return ctypes.string_at(self.base + o, n)


def read_number(W, x):
    """the integer a program value is, or None when it is not a number (a reclaimed block's bytes)"""
    if 0 <= x < 65536: return x
    if x < 65536 or x + 24 > 4096 * 65536: return None
    return W.ld(x + 16) if W.bytes_at(x, 16) == W.int32_cid else None


class Array:
    """the array's atom and its rows, driven as core.vs drives them"""
    def __init__(self, W, rounds):
        self.W = W; t = W.t[0]
        self.rounds = rounds
        self.key0 = t.R["runtime_box_i32"](0)               # the map's chunk key: the program number 0 (a box: raw 0 is nil), as core.vs's (rt-passoc old ci ...)
        b = t.K["alloc_block"](3); t.K["eve_int32_cid"](b)
        W.int32_cid = W.bytes_at(b, 16); t.K["free_block_off"](b)
        elems = [0] * N
        chunk = t.K["vec_create"]()
        for x in elems: chunk = t.pr("rt-vconj-lin")(chunk, t.R["runtime_box_i32"](x))
        blk = t.pr("rt-acc-sized")(self.box(t, N))
        for x in elems: t.pr("rt-accpush")(blk, t.R["runtime_box_i32"](x))
        m = t.pr("rt-passoc")(t.pr("rt-map0")(), self.box(t, BK_VALUE), blk)
        v0 = t.pr("rt-passoc")(m, self.key0, chunk)
        self.a = t.pr("rt-atom-new")(0)                    # core.vs prog-h-ea-new: a placeholder, the version written in
        t.pr("rt-atom-write!")(self.a, v0)

    def chunk_of(self, t, root):
        """the chunk the version map holds under key 0: the kernel's own lookup with the key block the program's rows mint (k7tokey of a number: tkn)"""
        k = t.K["tkn"](0.0)
        c = t.R["runtime_get"](root, k)
        t.K["free_block_off"](k)
        return c

    def box(self, t, v):
        b = t.K["alloc_block"](3); assert b > 0, b
        t.K["eve_int32_cid"](b); ctypes.c_int32.from_address(self.W.base + b + 16).value = v
        return b

    # --- the rows -----------------------------------------------------------------------------------------------------------------
    def aset(self, t, j, v):
        """prog-h-ea-aset, the persistent-version arm (a loop on a lost CAS); answers the (old, nv) it retired"""
        P, K = t.P, t.K
        while True:
            e = t.pr("rt-epoch-pin")()
            old = t.pr("rt-atom-peek")(self.a)
            c = self.chunk_of(t, old)
            nc = t.pr("rt-passoc")(c, t.R["runtime_box_i32"](j), t.R["runtime_box_i32"](v))       # a program's number stored in a chunk is a box (cached below 4,096)
            nv = t.pr("rt-passoc")(old, self.key0, nc)
            r = P["kcas"](self.a, old, nv)
            if self.W.ld(r + 16) == 1:
                t.pr("rt-atom-retire!")(self.a, old, nv)
                t.pr("rt-epoch-unpin")(e)
                return old, nv
            t.pr("rt-epoch-unpin")(e)

    def pin(self, t):
        return t.pr("rt-epoch-pin")()

    def peek(self, t):
        return t.pr("rt-atom-peek")(self.a)

    def read(self, t, root, j):
        """the read of prog-h-ea-aget past the peek: the chunk of the root, element j"""
        c = self.chunk_of(t, root)
        return t.pr("rt-aget1")(c, t.R["runtime_box_i32"](j)), c

    def unpin(self, t, e):
        t.pr("rt-epoch-unpin")(e)

    def token(self, e): return self.W.ld(e + 16)


class Report:
    def __init__(self): self.lock = threading.Lock(); self.bad = []; self.reads = 0; self.writes = 0; self.first = None
    def add(self, **kw):
        with self.lock:
            self.bad.append(kw)
            if self.first is None: self.first = kw


results = []


def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)


def counters(W):
    t = W.t[0]; o = t.K["alloc_block"](3)
    t.K["retire_counters"](o); r = [W.ld(o + 4 * i) for i in range(10)]; t.K["free_block_off"](o)
    return dict(zip("listn retired freed_now swept stale overflow ring_slots sweeps mode2 refused".split(), r))


def post_mortem(W, A, log, ctl, f):
    """where the version the bad read held sits in the writer's history (the log: per aset the old/new root and chunk, the epoch at the CAS and after
    the retire), and whether its blocks are allocated NOW"""
    t = W.t[0]; seq = W.ld(ctl + 8)
    free = lambda b: t.K["alloc_kstat_block_free"](b) if b else None
    hist = {}
    for i in range(min(seq, 256)):
        q = seq - 1 - i
        e = log + 32 * (q & 255)
        if W.ld(e) != q: continue
        rec = dict(seq=q, old=W.ld(e + 4), old_chunk=W.ld(e + 8), new=W.ld(e + 12), new_chunk=W.ld(e + 16), epoch_cas=W.ld(e + 20), epoch_after_retire=W.ld(e + 24))
        if f["root"] in (rec["old"], rec["new"]): hist.setdefault("root", []).append(rec)
        if f["chunk"] in (rec["old_chunk"], rec["new_chunk"]): hist.setdefault("chunk", []).append(rec)
    return dict(writes_at_stop=seq, root_free_now=free(f["root"]), chunk_free_now=free(f["chunk"]), history=hist)


def run_two(kpath, rpath, ppath, rounds, readers, delay, strict=False):
    """the writer and `readers` readers, each a real OS thread running ONE long wasm call (DRIVER_WAT): no Python between the rows' steps"""
    W = World(kpath, rpath, ppath, 1 + readers)
    A = Array(W, rounds)
    t0 = W.t[0]
    ctl = t0.K["alloc_block"](5)
    res = [t0.K["alloc_block"](5) for _ in range(readers)]
    cls = next(c for c in range(15) if t0.K["class_to_block_size"](c) >= 256 * 32)
    stages = [t0.K["alloc_block"](6) for _ in range(readers)] if strict else [0] * readers       # a 256-B staging block per reader for the strict peek
    log = t0.K["alloc_block"](cls); assert log > 0
    ctypes.memset(W.base + log, 0, 256 * 32)
    for blk in [ctl] + res: ctypes.memset(W.base + blk, 0, 64)        # a block is handed back as it was (rule 12): the harness zeroes ITS OWN cells
    maxval = rounds
    ths = [threading.Thread(target=lambda: t0.D["writer_loop"](A.a, rounds, N, ctl, log))]
    ths += [threading.Thread(target=(lambda i=i: W.t[1 + i].D["reader_loop"](A.a, ctl, res[i], delay, maxval, 12345 + 77 * i, stages[i]))) for i in range(readers)]
    t1 = time.time()
    for th in ths: th.start()
    for th in ths: th.join()
    wall = time.time() - t1
    out = {"deref_failures_retried": sum(W.ld(r + 52) for r in res), "writes": W.ld(ctl + 8), "reads": sum(W.ld(r + 56) for r in res), "bad": sum(W.ld(r + 4) for r in res), "first": None}
    for i, r in enumerate(res):
        if W.ld(r + 48):
            out["first"] = dict(reader=i, x=W.ld(r + 16), root=W.ld(r + 20), chunk=W.ld(r + 24), token=W.ld(r + 28), epoch=W.ld(r + 32),
                                min_safe=W.ld(r + 36), j=W.ld(r + 40), read_no=W.ld(r + 44),
                                bytes=W.bytes_at(W.ld(r + 16), 24).hex() if 65536 <= W.ld(r + 16) < 0x0f000000 else None)
            out["post_mortem"] = post_mortem(W, A, log, ctl, out["first"])
            break
    return out, counters(W), wall


def p1(kpath, rpath, ppath, rounds):
    """control: one thread; the reader pins and peeks, the writer then writes a burst (retire + sweep after each), the reader reads"""
    W = World(kpath, rpath, ppath, 1); t = W.t[0]; A = Array(W, rounds)
    bad = 0; last = 0; n_reads = 0
    for r in range(1, rounds + 1):
        e = A.pin(t); root = A.peek(t)
        for j in range(N): A.aset(t, j, r)
        for j in range(N):
            x, c = A.read(t, root, j); n = read_number(W, x); n_reads += 1
            if n != r - 1: bad += 1                  # the pinned root is round r-1: every element still reads r-1, never a later number, never a non-number
        A.unpin(t, e)
    return bad, n_reads


def main():
    args = sys.argv[1:]

    def opt(flag, dflt):
        if flag in args:
            i = args.index(flag); v = args[i + 1]; del args[i:i + 2]; return v
        return dflt
    rounds = int(opt("--rounds", "300")); readers = int(opt("--readers", "2")); only = set(opt("--only", "p1,p2,p3,p4,p5").split(","))
    if len(args) >= 3: kpath, rpath, ppath = args[:3]
    else:
        kpath, rpath = os.path.join(KDIR, "kernel.wasm"), os.path.join(KDIR, "runtime.wasm")
        ppath = os.path.join(tempfile.mkdtemp(prefix="pinret-"), "program-runtime.wasm")
        subprocess.check_call(["wat2wasm", "--enable-threads", "--enable-exceptions", "--enable-multi-memory",
                               os.path.join(KDIR, "program-runtime.wat"), "-o", ppath])
    print(f"INFO load {open('/proc/loadavg').read().split()[0]}  kernel {os.path.getsize(kpath)} B", flush=True)
    if "p1" in only:
        bad, n = p1(kpath, rpath, ppath, min(rounds, 200))
        check("p1 control: one thread, a pinned root read after a burst of retiring asets (+ sweeps) is still the old version", bad == 0, f"{bad} bad of {n} reads")
    for name, delay, strict in (("p2", 0, False), ("p3", 2000, False), ("p4", 0, True), ("p5", 2000, True)):
        if name not in only: continue
        o, c, wall = run_two(kpath, rpath, ppath, rounds, readers, delay, strict)
        d = f"{o['bad']} bad of {o['reads']} reads, {o['writes']} writes, {wall:.1f}s, atom_deref timeouts retried {o['deref_failures_retried']}, counters {c}"
        what = ("tight" if delay == 0 else f"STALLED ({delay} spins holding the pin)") + (", STRICT peek (atom_deref retried until it answers 1)" if strict else "")
        check(f"{name} two real threads ({readers} {what} reader(s) + the writer): every pinned read is an int box <= {rounds}", o["bad"] == 0, d)
        if o["first"]: print("   FIRST BAD READ: " + repr(o["first"]), flush=True); print("   POST-MORTEM: " + repr(o.get("post_mortem")), flush=True)


if __name__ == "__main__":
    main()
    print(f"PIN-RETIRE-THREADS: {sum(results)}/{len(results)} PASS", flush=True)
    sys.exit(0 if results and all(results) else 1)
