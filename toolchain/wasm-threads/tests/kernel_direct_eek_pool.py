#!/usr/bin/env python3
"""D-OPT-4, port-direct (tooling, not product code): the EEK POOL — one host draw keys 64 epochs.

enc.vs eek_pool_issue / eek_pool_fill over the standalone enc.wasm (`vs/scripts/kernel-module-build --out <dir> enc`: alloc +
sha256 + aes + enc over one env/memory import — the key ring's fast path without the whole-kernel rebuild) or over
kernel.wasm, which carries the same functions. The harness plays program_runtime.vs eek_issue's part: eek_pool_issue, and
when it answers 0, eek_pool_block, one host draw of 64 x 44 B into its +16 (os.urandom, recorded; or a failing errno),
eek_pool_fill. Every key the ring holds is read back (eek_find -> eek_entry_off: key @+12, IV @+44) and matched to the slice
of the draw it came from.

  p1  640 consecutive epochs: 10 draws; epoch E0 + k holds slice k of its draw (key = bytes 0-31, IV = 32-43), exactly
  p2  every served slice is zero in its batch at once (the shred); a batch's 64th serve counts done = 64 with the whole draw zero;
      64,000 epochs reuse the released batches (a handful of distinct offsets, not 1,000). Since model-migration V21 a batch is an
      AREA of the key ring's claimed region (enc.vs ENC_EEK_BATCHES), claimed by its claim word and released at done = 64 — not
      an allocator block — so "freed" below reads "released" 
  p2c the batches lie inside the key ring's claimed region (model-migration V21)
  p3  the bound: a batch serves an epoch up to 63 away from its draw's (both ways) and never 64: at 64 its unserved slices are
      shredded (done = 64), a fresh batch is drawn, and the epoch takes slice 0 of it
  p4  a failed draw issues NO key (eek_find = -1), shreds what the host wrote, releases the batch, leaves the pool as it was; the
      next epoch draws again and is keyed
  p5  N real threads (one instance each over the one shared memory) issuing in a wasm loop, epochs from one atomic counter,
      every draw logged: every key the ring shows its epoch is a slice of exactly one draw, no slice serves twice
  p6  INFO: ns per issue in wasm — the pool (one host call per 64) against a host call per issue, the host a wasm filler, so
      the number is the pool's own bookkeeping (the host crossing is S5's)

usage: kernel_direct_eek_pool.py <enc.wasm | kernel.wasm> [--threads N] [--per-thread N]
Prints PASS/FAIL per check and `EEK-POOL: n/m PASS`; exit 0 only when every check passes."""
import ctypes, os, subprocess, sys, tempfile, threading, time
import wasmtime as w
from wasmtime import _ffi as _ffi


def _as_extern(self):   # wasmtime-py 45.0.0 wraps a SharedMemory pointer twice (vs/term/hosts/wasmtime/vs-mesh)
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)


w.SharedMemory._as_extern = _as_extern
sys.setswitchinterval(1e-5)

BATCH, SLICE, DRAW, POOL = 64, 44, 16, 64 + 3912   # enc.vs EEK_POOL_BATCH / _SLICE / ENC_EEK_BATCH_DRAW; root + ENC_BASE_OFF + ENC_EEK_POOL
results = []


def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)


class World:
    def __init__(self, path):
        c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
        self.eng = w.Engine(c)
        self.mod = w.Module.from_file(self.eng, path)
        self.mem = w.SharedMemory(self.eng, w.MemoryType(w.Limits(2048, 32768), shared=True))
        self.base = ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
        self.lock = threading.Lock(); self.draws = []; self.fail = False; self.ndraws = 0

    def ld(self, o): return ctypes.c_int32.from_address(self.base + o).value
    def ld64(self, o): return ctypes.c_uint64.from_address(self.base + o).value
    def get(self, o, n): return ctypes.string_at(self.base + o, n)
    def put(self, o, b): ctypes.memmove(self.base + o, b, len(b))


class Inst:
    """one thread's instance over the shared memory, playing program_runtime.vs eek_issue's part"""
    def __init__(self, W, tid):
        self.W = W; self.store = w.Store(W.eng)
        args = []
        for im in W.mod.imports:
            if im.module == "env" and im.name == "memory": args.append(W.mem); continue
            raise RuntimeError("unexpected import %s.%s" % (im.module, im.name))
        ex = w.Instance(self.store, W.mod, args).exports(self.store); self.raw = ex
        self.f ={e.name: (lambda fn: (lambda *a: fn(self.store, *a)))(ex[e.name]) for e in W.mod.exports}
        if "alloc_set_current_thread_id" in self.f: self.f["alloc_set_current_thread_id"](tid + 1)

    def draw(self, blk):
        """the host's random_get into the batch's draw: 0 and the bytes recorded, or an errno (the bytes written, then refused)"""
        W = self.W; b = os.urandom(BATCH * SLICE)
        self.pre = (blk, W.ld(blk + 4), W.get(blk + DRAW, BATCH * SLICE))   # the block as the allocator handed it back (never zeroed)
        W.put(blk + DRAW, b)
        with W.lock:
            W.ndraws += 1
            if W.fail: return 28
            W.draws.append(b)
        return 0

    def issue(self, root, epoch):
        if self.f["eek_pool_issue"](root, epoch): return "pool"
        blk = self.f["eek_pool_block"](); assert blk > 0, blk
        self.last_blk = blk
        return "drew" if self.f["eek_pool_fill"](root, epoch, blk, self.draw(blk)) else "failed"

    def key(self, root, epoch):
        i = self.f["eek_find"](root, epoch)
        if i < 0: return None
        e = self.f["eek_entry_off"](root, i); return self.W.get(e + 12, 32) + self.W.get(e + 44, 12)


def pool_word(W, root):
    v = W.ld64(root + POOL); return v >> 32, v & 0xffffffff


def retired(W, t, blk):
    """the batch blk was shredded whole (done = 64, its draw zero) and freed: read in the block itself, or — when the very next
    draw got blk back from the allocator (reuse proves the free) — in the snapshot the host draw took before writing"""
    b, done, draw = t.pre if t.pre[0] == blk else (blk, W.ld(blk + 4), W.get(blk + DRAW, BATCH * SLICE))
    return done == BATCH and draw == bytes(BATCH * SLICE)


def scratch(t, mb):
    """mb contiguous 1 MiB regions of the kernel's own (claim_region, the bump allocator), for the harness's own words"""
    b = t.f["claim_region"](); assert b > 0, b
    for k in range(1, mb):
        r = t.f["claim_region"](); assert r == b + k * (1 << 20), (b, k, r)
    return b


def setup(path, nthreads=1):
    W = World(path); T = [Inst(W, i) for i in range(nthreads)]
    root = T[0].f["enc_root"](); assert root > 1, root
    g = scratch(T[0], 1); W.put(g, os.urandom(32)); assert T[0].f["enc_init"](root, g, 1) == 1
    return W, T, root


def p1_p2_p3_p4(path):
    W, (t,), root = setup(path)
    # p1 / p2: 640 consecutive epochs from 1000
    keys = {}; zero_ok = True; full_ok = True; E0 = 1000
    for k in range(640):
        e = E0 + k; how = t.issue(root, e); keys[e] = t.key(root, e)
        blk, nxt = pool_word(W, root)
        s = blk + DRAW + (nxt - 1) * SLICE
        if W.get(s, SLICE) != bytes(SLICE): zero_ok = False
        if nxt == BATCH and (W.ld(blk + 4) != BATCH or W.get(blk + DRAW, BATCH * SLICE) != bytes(BATCH * SLICE)): full_ok = False
    exact = all(keys[E0 + k] == W.draws[k // BATCH][(k % BATCH) * SLICE:(k % BATCH + 1) * SLICE] for k in range(640))
    check("p1 640 epochs: 10 host draws, epoch E0+k keyed by slice k of its draw (key 0-31, IV 32-43), every key distinct",
          W.ndraws == 10 and exact and len(set(keys.values())) == 640, f"draws {W.ndraws} exact {exact} distinct {len(set(keys.values()))}")
    check("p2a each served slice is zero in its block at once; a batch's 64th serve: done = 64, its whole draw zero",
          zero_ok and full_ok, f"slices {zero_ok} batches {full_ok}")
    blks = set()
    for k in range(640, 64640):
        if t.issue(root, E0 + k) == "drew": blks.add(t.last_blk)
    check("p2b 64,000 more epochs: 1,000 draws whose blocks are freed and reused (few distinct offsets)",
          W.ndraws == 1010 and len(blks) <= 4, f"draws {W.ndraws} distinct blocks {len(blks)}")
    # p2c (model-migration V21): every batch is an area of the key ring's own claimed region (root .. root + 1 MiB), past
    # the pool word — never an allocator block, so no allocator page (what W1 exports) holds a key draw
    inside = all(root + 64 + 3920 <= b and b + DRAW + BATCH * SLICE <= root + (1 << 20) for b in blks | {t.last_blk})
    check("p2c every batch lies in the key ring's claimed region, past the pool word (V21: no key draw on an allocator page)",
          inside, f"root {root} batches {sorted(blks)[:4]}")
    # p3: the bound, forward
    e = 200000; n0 = W.ndraws
    t.issue(root, e); blk, _ = pool_word(W, root); d = W.draws[-1]
    t.issue(root, e + 1); t.issue(root, e + 63)
    ok63 = W.ndraws == n0 + 1 and t.key(root, e + 1) == d[SLICE:2 * SLICE] and t.key(root, e + 63) == d[2 * SLICE:3 * SLICE]
    t.issue(root, e + 64)
    ok64 = W.ndraws == n0 + 2 and t.key(root, e + 64) == W.draws[-1][:SLICE] and retired(W, t, blk)
    check("p3a forward: a batch keys its draw's epoch + 63; at + 64 its 61 unserved slices are shredded (done 64) and a fresh draw keys it",
          ok63 and ok64, f"+63 {ok63} +64 {ok64}")
    # p3: the bound, backward (a batch from a later epoch: a mapped slab's earlier boot, or a thread that drew ahead)
    e = 300000; n0 = W.ndraws
    t.issue(root, e); blk, _ = pool_word(W, root); d = W.draws[-1]
    t.issue(root, e - 63)
    okm63 = W.ndraws == n0 + 1 and t.key(root, e - 63) == d[SLICE:2 * SLICE]
    t.issue(root, e - 64)
    okm64 = W.ndraws == n0 + 2 and t.key(root, e - 64) == W.draws[-1][:SLICE] and retired(W, t, blk)
    check("p3b backward: a batch keys an epoch 63 below its draw's, never 64 (shredded, redrawn)", okm63 and okm64, f"-63 {okm63} -64 {okm64}")
    # p4: a failed draw
    e = 400000
    while pool_word(W, root)[1] < BATCH: t.issue(root, e); e += 1      # exhaust the batch: the next issue must draw
    word = W.ld64(root + POOL); W.fail = True; n0 = W.ndraws
    how = t.issue(root, e); fb = t.last_blk
    failed_ok = (how == "failed" and t.key(root, e) is None and W.ld64(root + POOL) == word and W.ndraws == n0 + 1
                 and W.get(fb + DRAW, BATCH * SLICE) == bytes(BATCH * SLICE) and W.ld(fb + 4) == BATCH)
    W.fail = False
    how2 = t.issue(root, e + 1)
    check("p4 a failed draw: no key for its epoch, the host's bytes shredded and the block freed, the pool unchanged; the next epoch draws and is keyed",
          failed_ok and how2 == "drew" and t.key(root, e + 1) == W.draws[-1][:SLICE], f"failed {failed_ok} next {how2}")


P5_DRIVER = r"""(module (import "env" "memory" (memory 2048 32768 shared))
  (import "k" "issue" (func $issue (param i32 i32) (result i32)))
  (import "k" "block" (func $block (result i32)))
  (import "k" "fill" (func $fill (param i32 i32 i32 i32) (result i32)))
  (import "k" "find" (func $find (param i32 i32) (result i32)))
  (import "k" "entry" (func $entry (param i32 i32) (result i32)))
  ;; ctl: +0 the epoch counter · +4 draws made · +8 the draw log's base · +12 the seed counter · +16 the log's capacity (draws)
  ;; the host draw: a xorshift stream seeded uniquely per draw, every draw also appended whole to the log
  (func $rg (param $b i32) (param $n i32) (param $ctl i32) (result i32) (local $s i64) (local $i i32) (local $k i32)
    (local.set $s (i64.add (i64.const 0x9E3779B97F4A7C15)
                           (i64.mul (i64.extend_i32_u (i32.atomic.rmw.add (i32.add (local.get $ctl) (i32.const 12)) (i32.const 1)))
                                    (i64.const 0xBF58476D1CE4E5B9))))
    (loop $l (local.set $s (i64.xor (local.get $s) (i64.shl (local.get $s) (i64.const 13))))
             (local.set $s (i64.xor (local.get $s) (i64.shr_u (local.get $s) (i64.const 7))))
             (local.set $s (i64.xor (local.get $s) (i64.shl (local.get $s) (i64.const 17))))
             (i64.store (i32.add (local.get $b) (local.get $i)) (local.get $s))
             (local.set $i (i32.add (local.get $i) (i32.const 8)))
             (br_if $l (i32.lt_u (local.get $i) (local.get $n))))
    (local.set $k (i32.atomic.rmw.add (i32.add (local.get $ctl) (i32.const 4)) (i32.const 1)))
    (if (i32.lt_u (local.get $k) (i32.load (i32.add (local.get $ctl) (i32.const 16))))   ;; past capacity: counted, not logged
      (then (memory.copy (i32.add (i32.load (i32.add (local.get $ctl) (i32.const 8))) (i32.mul (local.get $k) (local.get $n)))
                         (local.get $b) (local.get $n))))
    (i32.const 0))
  ;; n issues (eek_issue's shape), each epoch from the shared counter; out: per issue the epoch and the 44 B its ring entry
  ;; holds, or epoch -1 when the entry was overwritten before it was read (its epoch re-read around the copy)
  (func (export "run") (param $root i32) (param $ctl i32) (param $n i32) (param $out i32) (local $e i32) (local $b i32) (local $x i32) (local $ent i32)
    (loop $l
      (local.set $e (i32.atomic.rmw.add (local.get $ctl) (i32.const 1)))
      (if (i32.eqz (call $issue (local.get $root) (local.get $e)))
        (then (local.set $b (call $block))
              (drop (call $fill (local.get $root) (local.get $e) (local.get $b)
                                (call $rg (i32.add (local.get $b) (i32.const 16)) (i32.const 2816) (local.get $ctl))))))
      (i32.store (local.get $out) (i32.const -1))
      (local.set $x (call $find (local.get $root) (local.get $e)))
      (if (i32.ge_s (local.get $x) (i32.const 0))
        (then (local.set $ent (call $entry (local.get $root) (local.get $x)))
              (if (i32.eq (i32.atomic.load (local.get $ent)) (local.get $e))
                (then (memory.copy (i32.add (local.get $out) (i32.const 4)) (i32.add (local.get $ent) (i32.const 12)) (i32.const 44))
                      (if (i32.eq (i32.atomic.load (local.get $ent)) (local.get $e))
                        (then (i32.store (local.get $out) (local.get $e))))))))
      (local.set $out (i32.add (local.get $out) (i32.const 48)))
      (local.set $n (i32.sub (local.get $n) (i32.const 1)))
      (br_if $l (local.get $n)))))"""


def p5(path, nthreads, per):
    """N real threads at wasm speed: each runs eek_issue's shape in a wasm loop (no Python between issues)"""
    W, T, root = setup(path, nthreads)
    d = tempfile.mkdtemp(prefix="eekpool-p5-"); open(os.path.join(d, "d.wat"), "w").write(P5_DRIVER)
    subprocess.check_call(["wat2wasm", "--enable-threads", os.path.join(d, "d.wat"), "-o", os.path.join(d, "d.wasm")])
    dm = w.Module.from_file(W.eng, os.path.join(d, "d.wasm"))
    maxdraws = 8 * nthreads * per // 64 + 1024        # room past the ideal: a lost install or a stale batch draws again (measured 1.8x at 2 threads)
    size = 4096 + nthreads * per * 48 + maxdraws * BATCH * SLICE
    ctl = scratch(T[0], size // (1 << 20) + 1); outs = [ctl + 4096 + i * per * 48 for i in range(nthreads)]
    log = ctl + 4096 + nthreads * per * 48
    for i, v in enumerate((1000, 0, log, 1, maxdraws)): ctypes.c_int32.from_address(W.base + ctl + 4 * i).value = v
    D = []
    for t in T:
        k = t.raw
        D.append(w.Instance(t.store, dm, [W.mem, k["eek_pool_issue"], k["eek_pool_block"], k["eek_pool_fill"], k["eek_find"],
                                          k["eek_entry_off"]]).exports(t.store)["run"])
    errs = []
    def run(i):
        try: D[i](T[i].store, root, ctl, per, outs[i])
        except Exception as ex: errs.append(repr(ex))
    t0 = time.perf_counter()
    th = [threading.Thread(target=run, args=(i,)) for i in range(nthreads)]
    for x in th: x.start()
    for x in th: x.join()
    secs = time.perf_counter() - t0
    ndraw = W.ld(ctl + 4)
    slices = {}
    for k in range(min(ndraw, maxdraws)):
        dr = W.get(log + k * BATCH * SLICE, BATCH * SLICE)
        for j in range(BATCH): slices[dr[j * SLICE:(j + 1) * SLICE]] = 0
    keys = []; epochs = []
    for i in range(nthreads):
        for r in range(per):
            o = outs[i] + r * 48
            if W.ld(o) != -1: epochs.append(W.ld(o)); keys.append(W.get(o + 4, SLICE))
    stray = 0
    for k in keys:
        if k in slices: slices[k] += 1
        else: stray += 1
    twice = sum(1 for v in slices.values() if v > 1)
    check(f"p5 {nthreads} threads x {per} issues in wasm: every key a slice of one draw, none served twice, all distinct",
          not errs and ndraw <= maxdraws and stray == 0 and twice == 0 and len(set(keys)) == len(keys)
          and len(set(epochs)) == len(epochs) and len(keys) > 0.9 * nthreads * per,
          f"keys read {len(keys)} distinct {len(set(keys))} stray {stray} twice {twice} draws {ndraw} (ideal {nthreads * per // 64}) "
          f"{secs:.2f} s errors {errs[:1]}")


def p6(path):
    """per issue, in wasm: eek_issue's old shape (a host draw of 44 B per epoch) against the pool's (a draw of 64 x 44 B per 64
    epochs), the host draw either wasmtime's NATIVE WASI random_get (the real crossing, wasmtime-py 45 = the CLI's engine) or
    a wasm filler (the bookkeeping alone)"""
    drv = r"""(module (import "env" "memory" (memory 2048 32768 shared))
      (import "k" "issue" (func $issue (param i32 i32) (result i32)))
      (import "k" "fill" (func $fill (param i32 i32 i32 i32) (result i32)))
      (import "k" "alloc" (func $alloc (param i32) (result i32)))
      (import "k" "block" (func $block (result i32)))
      (import "k" "eek_alloc" (func $eek_alloc (param i32 i32 i32 i32 i32) (result i32)))
      (import "k" "free" (func $free (param i32) (result i32)))
      (import "h" "random_get" (func $rg (param i32 i32) (result i32)))
      (export "memory" (memory 0))   ;; the WASI caller's memory: wasmtime's random_get writes through the caller's export
      ;; the pool: eek_issue's new shape
      (func (export "pooled") (param $root i32) (param $e i32) (param $n i32) (local $b i32)
        (loop $l
          (if (i32.eqz (call $issue (local.get $root) (local.get $e)))
            (then (local.set $b (call $block))
                  (drop (call $fill (local.get $root) (local.get $e) (local.get $b)
                                    (call $rg (i32.add (local.get $b) (i32.const 16)) (i32.const 2816))))))
          (local.set $e (i32.add (local.get $e) (i32.const 1)))
          (local.set $n (i32.sub (local.get $n) (i32.const 1)))
          (br_if $l (local.get $n))))
      ;; before the pool: eek_issue's old shape (a class-4 block, one draw of 44 B, eek_alloc, the shred, the free)
      (func (export "single") (param $root i32) (param $e i32) (param $n i32) (local $b i32)
        (loop $l
          (local.set $b (call $alloc (i32.const 4)))
          (if (i32.eqz (call $rg (local.get $b) (i32.const 44)))
            (then (drop (call $eek_alloc (local.get $root) (local.get $e) (local.get $b) (i32.add (local.get $b) (i32.const 32)) (i32.const 0)))))
          (memory.fill (local.get $b) (i32.const 0) (i32.const 44))
          (drop (call $free (local.get $b)))
          (local.set $e (i32.add (local.get $e) (i32.const 1)))
          (local.set $n (i32.sub (local.get $n) (i32.const 1)))
          (br_if $l (local.get $n)))))"""
    filler = r"""(module (import "env" "memory" (memory 2048 32768 shared))
      (func (export "random_get") (param $b i32) (param $n i32) (result i32) (local $s i64) (local $i i32)
        (local.set $s (i64.const 0x9E3779B97F4A7C15))
        (loop $l (local.set $s (i64.xor (local.get $s) (i64.shl (local.get $s) (i64.const 13))))
                 (local.set $s (i64.xor (local.get $s) (i64.shr_u (local.get $s) (i64.const 7))))
                 (local.set $s (i64.xor (local.get $s) (i64.shl (local.get $s) (i64.const 17))))
                 (i64.store (i32.add (local.get $b) (local.get $i)) (local.get $s))
                 (local.set $i (i32.add (local.get $i) (i32.const 8)))
                 (br_if $l (i32.lt_u (local.get $i) (local.get $n))))
        (i32.const 0)))"""
    W, (t,), root = setup(path)
    t.store.set_wasi(w.WasiConfig())
    d = tempfile.mkdtemp(prefix="eekpool-")
    mods = {}
    for name, src in (("drv", drv), ("fill", filler)):
        open(os.path.join(d, name + ".wat"), "w").write(src)
        subprocess.check_call(["wat2wasm", "--enable-threads", os.path.join(d, name + ".wat"), "-o", os.path.join(d, name + ".wasm")])
        mods[name] = w.Module.from_file(W.eng, os.path.join(d, name + ".wasm"))
    lk = w.Linker(W.eng); lk.define_wasi()
    hosts = {"wasi": lk.get(t.store, "wasi_snapshot_preview1", "random_get"),
             "filler": w.Instance(t.store, mods["fill"], [W.mem]).exports(t.store)["random_get"]}
    kx = t.raw                                         # the thread's own instance (a second one would re-run the data segments)
    N = 200000; e = 10_000_000
    for host, rg in hosts.items():
        dx = w.Instance(t.store, mods["drv"], [W.mem, kx["eek_pool_issue"], kx["eek_pool_fill"], kx["alloc_block"], kx["eek_pool_block"], kx["eek_alloc"],
                                               kx["free_block_off"], rg]).exports(t.store)
        dx["single"](t.store, root, e, 2000); dx["pooled"](t.store, root, e + 2000, 2000); e += 10_000   # warm
        rows = []
        for rep in range(5):
            t0 = time.perf_counter(); dx["single"](t.store, root, e, N); a = (time.perf_counter() - t0) / N * 1e9; e += N + 1000
            t0 = time.perf_counter(); dx["pooled"](t.store, root, e, N); b = (time.perf_counter() - t0) / N * 1e9; e += N + 1000
            rows.append((a, b))
        print(f"INFO p6 [{host}] ns per issue, (one draw per epoch, the pool) x5 interleaved: "
              + "; ".join(f"({a:.0f}, {b:.0f})" for a, b in rows) + f"; load {open('/proc/loadavg').read().split()[0]}", flush=True)


def main():
    path = sys.argv[1]
    def opt(flag, dflt):
        return int(sys.argv[sys.argv.index(flag) + 1]) if flag in sys.argv else dflt
    p1_p2_p3_p4(path)
    p5(path, opt("--threads", 4), opt("--per-thread", 20000))
    if os.environ.get("EEK_POOL_TIMING"): p6(path)


if __name__ == "__main__":
    main()
    print(f"EEK-POOL: {sum(results)}/{len(results)} PASS", flush=True)
    sys.exit(0 if results and all(results) else 1)
