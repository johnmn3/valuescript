#!/usr/bin/env python3
"""Act 5 Phase 1 kernel-direct: THE TRANSIENT OWNER PROTOCOL (tooling, not product code).

python `wasmtime` over kernel.wasm, ONE shared memory and one kernel instance per "thread" -- what the mesh hosts do
(vs/wasm-threads/mesh.mjs, vs/term/hosts/wasmtime/vs-mesh): wasm globals are per instance, so each instance carries its
own allocator id (alloc.vs ThreadUnsafe_ALLOC_CURRENT_THREAD_ID), set the way the hosts set it: main 1 (the link driver at
program start), a worker its id + 1 (mesh.mjs `id + 1`), 0 = an instance no host gave an id. The protocol (tally.vs):
a transient's own blocks carry TRANSIENT (bit 12 of their descriptor's FLAGS word); their owner is the block's page owner
against the instance's allocator id; every transient mutator runs the owner guard; every publishing store refuses a
TRANSIENT value; persistent! clears it; a free forgets it.

  map (hamt.vs; the program's map / set transients are these: program_runtime.vs tr_*)
    m1  (i)   owner mutation: A makes t = hm_transient(P), 200 x hm_assoc_mut_off -- each answers t, count 250, t TRANSIENT,
              the source P untouched; the root child (a node this transient made) TRANSIENT; its FLAGS low 16 bits 0
    m2  (ii)  off-owner mutation traps: B's hm_assoc_mut_off / hm_persistent / hm_take_root on A's live t trap; t unchanged
    m3  (iii) publishing a transient traps: atom_alloc_root(t), atom_alloc(slot of t), tally_atom_cas(a, P, t); a still P
    m4  (iv)  persistent! then publish: hm_persistent(t, 1) clears TRANSIENT on t and its nodes; tally_atom_cas installs t;
              B reads it (count 250)
    m5        a persisted transient: A's hm_assoc_mut_off traps (the guard: no longer TRANSIENT)
    m6        dissoc!'s re-seal (hm_persistent(t, 0)): the root stays TRANSIENT, its nodes do not; assoc! then works
    m7        two transients of one thread never share nodes: hm_transient of a live transient traps
    m8        a free forgets TRANSIENT: a freed transient root's block, handed out again, reads not TRANSIENT
  vector (vec_transient.vs)
    v1  (i)   A: vec_transient + 40 vec_push_mut_spill (tail, then the single-level spill) -- each answers t, the pad @+269
              reads 0, t TRANSIENT
    v2  (ii)  B's vec_push_mut_spill / vec_unmark_transient (unguarded before) / vec_persistent on A's t trap
    v3  (iii) atom_alloc_root(t) traps
    v4  (iv)  vec_persistent(t): TRANSIENT off, tag T_VEC; atom_alloc_root(t) publishes; every element reads back
    v5        a persisted transient: vec_push_mut_spill traps
  linear conj (vec.vs vec_conj_lin; tally_linear_guard)
    l1        A: 2,100 linear pushes, the same root, the pad @+269 reads 0, count 2,100
    l2        B's vec_conj_lin on A's root traps; the count is unchanged
    l3        BOUND: a root on a shared owner-0 page (an id-0 instance made it) passes another thread's guard
  U10 (scope §8) -- two workers, real OS threads (the package releases the GIL inside wasm)
    w1        the ids: A reads 1 and B reads 2 back (alloc_current_thread_id), the ids the hosts publish
    w2        A and B, concurrently, each build their own transient from one shared persistent map (2,000 assoc! each),
              persistent! it and publish it into their own atom -- no trap, counts exact, both values readable by both
    w3        while A keeps writing its live transient, B's write to it traps (B's thread) and A's writes all land
    w4        BOUND: two instances with no allocator id (0) are one identity -- D's write to C's transient does not trap

  --bench   ns per op, in-wasm loops (a WAT driver importing the kernel's exports), best of 3, on this kernel and on any
            --base <kernel.wasm>: map assoc! (hm_assoc_mut_off into one transient, 20,000 keys), linear conj
            (vec_conj_lin, 20,000 pushes), vector conj! (vec_transient + 32 vec_push_mut_spill + vec_persistent, per push)

usage: kernel_direct_transient_owner.py [<kernel.wasm>] [--bench] [--base <kernel.wasm>] [--only m1,v2,...]
Prints PASS/FAIL per check and `KERNEL-TRANSIENT-OWNER: n/m PASS`; exit 0 only when every check passes."""
import ctypes, os, subprocess, sys, tempfile, threading, time
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):   # wasmtime-py 45.0.0 wraps a SharedMemory pointer twice (vs/term/hosts/wasmtime/vs-mesh)
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))
ROOT_CHILD_INNER = 261 + 16      # hamt.vs ROOT_CHILD_OFF + EXTCID_INNER_OFF: the root's child node
NODE_FLAGS_OFF = 257             # hamt.vs: kv_total << 16 | the low half that once held the edit id
VEC_PAD_OFF = 269                # vec.vs VEC_PAD_OFF (VEC_OWNER_OFF before Act 5 Phase 1)
TAG_OFF = 256

def engine():
    c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
    return w.Engine(c)

class Inst:
    """one thread's kernel instance over the world's shared memory"""
    def __init__(self, eng, mod, mem):
        self.store = w.Store(eng)
        L = w.Linker(eng); L.define(self.store, "env", "memory", mem)
        self.ex = L.instantiate(self.store, mod).exports(self.store)
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def has(self, n):
        try: self.ex[n]; return True
        except KeyError: return False

class World:
    def __init__(self, kpath, ids):
        self.eng = engine(); self.mod = w.Module.from_file(self.eng, kpath)
        self.mem = w.SharedMemory(self.eng, w.MemoryType(w.Limits(2048, 32768), shared=True))
        # every instance first: instantiation re-runs the kernel's active data segments into the shared memory (the mesh
        # hosts instantiate every thread before main runs)
        self.t = [Inst(self.eng, self.mod, self.mem) for _ in ids]
        self.base = ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
        for i in range(32): ctypes.c_uint8.from_address(self.base + 592 + i).value = os.urandom(1)[0]   # the slab's salt
        for t, i in zip(self.t, ids):
            if i: t.f("alloc_set_current_thread_id", i)
    def ld(self, off): return ctypes.c_int32.from_address(self.base + off).value
    def ld8(self, off): return ctypes.c_uint8.from_address(self.base + off).value
    def box(self, t, v):
        b = t.f("alloc_block", 3); assert b > 0, b
        t.f("eve_int32_cid", b); ctypes.c_int32.from_address(self.base + b + 16).value = v; return b
    def slot(self, t, b):
        s = t.f("alloc_block", 4); assert s > 0, s
        t.f("slot_store_root", s, b); return s
    def mkmap(self, t, n, off=0):
        r = t.f("hm_create")
        for i in range(n): r = t.f("hm_assoc_off", r, self.box(t, off + i), self.box(t, i))
        return r

results = []
def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)

def traps(fn):
    """(True, the trap's last line) when fn traps, else (False, its answer)"""
    try:
        return False, fn()
    except w.Trap as e:
        return True, (str(e).strip().splitlines() or ["trap"])[-1]
    except Exception as e:                     # wasmtime raises WasmtimeError subclasses for some traps
        return True, (str(e).strip().splitlines() or [repr(e)])[-1]

def map_checks(W, want):
    A, B = W.t[0], W.t[1]
    tp = lambda x: A.f("tally_transient_p", x)
    P = W.mkmap(A, 50)
    t = A.f("hm_transient", P)
    ok = t > 0
    for i in range(200):
        r = A.f("hm_assoc_mut_off", t, W.box(A, 1000 + i), W.box(A, i))
        ok = ok and r == t
    child = W.ld(t + ROOT_CHILD_INNER)
    if want("m1"):
        check("m1 (i): the owner's 200 assoc! into its transient each answer t; count 250; t TRANSIENT; the source P untouched (count 50)",
              ok and A.f("hm_count", t) == 250 and tp(t) == 1 and A.f("hm_count", P) == 50,
              f"count {A.f('hm_count', t)}, TRANSIENT {tp(t)}, P {A.f('hm_count', P)}")
        check("m1 (i): the root child (a node the transient's writes made) is TRANSIENT and its FLAGS low 16 bits are 0 (no edit id)",
              tp(child) == 1 and (W.ld(child + NODE_FLAGS_OFF) & 0xFFFF) == 0, f"child {child} TRANSIENT {tp(child)} flags {W.ld(child + NODE_FLAGS_OFF) & 0xFFFF:#x}")
    if want("m2"):
        a, why = traps(lambda: B.f("hm_assoc_mut_off", t, W.box(B, 5000), W.box(B, 1)))
        b, why2 = traps(lambda: B.f("hm_persistent", t, 1))
        c, why3 = traps(lambda: B.f("hm_take_root", t, P))
        check("m2 (ii): another thread's assoc! / persistent! / root take on a live transient each TRAP; the transient is unchanged",
              a and b and c and A.f("hm_count", t) == 250 and tp(t) == 1, f"{why} / {why2} / {why3}; count {A.f('hm_count', t)}")
    at = A.f("atom_alloc_root", P)
    if want("m3"):
        a, why = traps(lambda: A.f("atom_alloc_root", t))
        b, why2 = traps(lambda: A.f("atom_alloc", W.slot(A, t)))
        c, why3 = traps(lambda: A.f("tally_atom_cas", at, P, t))
        check("m3 (iii): publishing a live transient TRAPS -- an atom made with it (atom_alloc_root, atom_alloc) and a CAS installing it",
              a and b and c and A.f("tally_atom_value", at) == P, f"{why} / {why2} / {why3}; atom holds P: {A.f('tally_atom_value', at) == P}")
    if want("m4") or want("m5"):
        r = A.f("hm_persistent", t, 1)
        won = A.f("tally_atom_cas", at, P, t)
        if want("m4"):
            check("m4 (iv): persistent! clears TRANSIENT on the root and its nodes; the CAS then installs it; the other thread reads it",
                  r == t and tp(t) == 0 and tp(child) == 0 and won == 1 and A.f("tally_atom_value", at) == t and B.f("hm_count", t) == 250,
                  f"root {tp(t)} child {tp(child)} won {won} B count {B.f('hm_count', t)}")
        if want("m5"):
            a, why = traps(lambda: A.f("hm_assoc_mut_off", t, W.box(A, 7000), W.box(A, 1)))
            check("m5: assoc! on a persisted transient TRAPS (the guard: no longer TRANSIENT)", a and A.f("hm_count", t) == 250, why)
    if want("m6"):
        t3 = A.f("hm_transient", P)
        for i in range(20): A.f("hm_assoc_mut_off", t3, W.box(A, 2000 + i), W.box(A, i))
        A.f("hm_persistent", t3, 0)
        c3 = W.ld(t3 + ROOT_CHILD_INNER)
        r = A.f("hm_assoc_mut_off", t3, W.box(A, 3000), W.box(A, 1))
        check("m6: dissoc!'s re-seal (hm_persistent done 0) keeps the root TRANSIENT and clears its nodes; a later assoc! works (count 71)",
              tp(t3) == 1 and tp(c3) == 0 and r == t3 and A.f("hm_count", t3) == 71, f"root {tp(t3)} child {tp(c3)} count {A.f('hm_count', t3)}")
    if want("m7"):
        t4 = A.f("hm_transient", P)
        a, why = traps(lambda: A.f("hm_transient", t4))
        check("m7: a transient of a live transient TRAPS (two transients of one thread never reach each other's nodes)", a, why)
    if want("m8"):
        t5 = A.f("hm_transient", P)
        was = tp(t5)
        A.f("free_block_off", t5)
        again = None
        got = []
        for _ in range(4096):
            b = A.f("alloc_block", 7); got.append(b)
            if b == t5: again = b; break
        check("m8: a freed transient root's block, handed out again, is not TRANSIENT (tl_forget clears bit 12)",
              was == 1 and again == t5 and tp(again) == 0, f"before {was}, reused {again is not None} after {len(got)} allocations")

def vec_checks(W, want):
    A, B = W.t[0], W.t[1]
    tp = lambda x: A.f("tally_transient_p", x)
    els = [W.box(A, 100 + i) for i in range(40)]
    t = A.f("vec_transient", 0)
    ok = t > 0; pads = set()
    for e in els:
        r = A.f("vec_push_mut_spill", t, W.slot(A, e)); ok = ok and r == t; pads.add(W.ld(t + VEC_PAD_OFF))
    if want("v1"):
        check("v1 (i): the owner's 40 conj! (tail, then the single-level spill) each answer t; the pad @+269 reads 0; t TRANSIENT",
              ok and pads == {0} and tp(t) == 1 and W.ld(t + 257) == 40, f"pads {pads} count {W.ld(t + 257)}")
    if want("v2"):
        a, why = traps(lambda: B.f("vec_push_mut_spill", t, W.slot(B, W.box(B, 9))))
        b, why2 = traps(lambda: B.f("vec_unmark_transient", t))
        c, why3 = traps(lambda: B.f("vec_persistent", t))
        check("v2 (ii): another thread's conj! / unmark (unguarded before) / persistent! on a live transient vector each TRAP; t unchanged",
              a and b and c and W.ld(t + 257) == 40 and tp(t) == 1 and W.ld8(t + TAG_OFF) == 0x1B, f"{why} / {why2} / {why3}")
    if want("v3"):
        a, why = traps(lambda: A.f("atom_alloc_root", t))
        check("v3 (iii): an atom made with a live transient vector TRAPS", a, why)
    if want("v4") or want("v5"):
        r = A.f("vec_persistent", t)
        pub, why = traps(lambda: A.f("atom_alloc_root", t))
        back = all(A.f("vec_nth_off", t, i) == els[i] for i in range(40))
        if want("v4"):
            check("v4 (iv): persistent! clears TRANSIENT and retags T_VEC; the atom then takes it; every element reads back",
                  r == t and tp(t) == 0 and W.ld8(t + TAG_OFF) == 0x12 and not pub and why > 0 and back,
                  f"TRANSIENT {tp(t)} tag {W.ld8(t + TAG_OFF):#x} publish trapped {pub} read back {back}")
        if want("v5"):
            a, why = traps(lambda: A.f("vec_push_mut_spill", t, W.slot(A, els[0])))
            check("v5: conj! on a persisted transient vector TRAPS", a, why)

def lin_checks(W, want):
    A, B, C = W.t[0], W.t[1], W.t[2]
    pool = [W.box(A, i) for i in range(2100)]
    r = A.f("vec_create"); ok = True; pads = set()
    for i, x in enumerate(pool):
        ok = ok and A.f("vec_conj_lin", r, x) == r
        if i in (0, 31, 32, 64, 1056, 2099): pads.add(W.ld(r + VEC_PAD_OFF))
    if want("l1"):
        check("l1: the owner's 2,100 linear pushes answer the same root; the pad @+269 reads 0 (no stamp); count 2,100",
              ok and pads == {0} and A.f("vec_count", r) == 2100, f"pads {pads} count {A.f('vec_count', r)}")
    if want("l2"):
        a, why = traps(lambda: B.f("vec_conj_lin", r, pool[0]))
        check("l2: another thread's linear conj onto the owner's root TRAPS; the count is unchanged", a and A.f("vec_count", r) == 2100, why)
    if want("l3"):
        rc = C.f("vec_create")
        a, why = traps(lambda: A.f("vec_conj_lin", rc, pool[1]))
        check("l3 BOUND: a root on a shared owner-0 page (an id-0 instance made it) passes another thread's guard (no one to attribute it to)",
              not a and A.f("read_page_owner", A.f("page_of", rc)) == 0 and A.f("vec_count", rc) == 1, f"trapped {a} {why if a else ''}")

def u10_checks(kpath, want):
    W = World(kpath, (1, 2))
    A, B = W.t
    if want("w1"):
        check("w1: each instance reads back the allocator id its host published (main 1, worker 2: mesh.mjs `id + 1`)",
              A.f("alloc_current_thread_id") == 1 and B.f("alloc_current_thread_id") == 2)
    P = W.mkmap(A, 50)
    if want("w2"):
        out = [None, None]; err = [None, None]; go = threading.Barrier(2)
        def build(i):
            T = W.t[i]
            try:
                keys = [W.box(T, 100000 * (i + 1) + j) for j in range(2000)]; v = W.box(T, i)
                at = T.f("atom_alloc_root", P)
                go.wait()
                t = T.f("hm_transient", P)
                for k in keys:
                    if T.f("hm_assoc_mut_off", t, k, v) != t: raise RuntimeError("assoc! answered another root")
                T.f("hm_persistent", t, 1)
                if T.f("tally_atom_cas", at, P, t) != 1: raise RuntimeError("publish lost")
                out[i] = (at, t)
            except BaseException as e:
                err[i] = (str(e).strip().splitlines() or [repr(e)])[-1]
        th = [threading.Thread(target=build, args=(i,)) for i in range(2)]
        for x in th: x.start()
        for x in th: x.join()
        good = err == [None, None] and all(o and W.t[0].f("hm_count", o[1]) == 2050 and W.t[1].f("hm_count", o[1]) == 2050 for o in out)
        check("w2: two OS threads (ids 1, 2), each building its own transient from one shared map (2,000 assoc! each), persistent! and "
              "publish into its own atom -- no trap, both counts 2,050 read by both", good, f"errors {err}")
    if want("w3"):
        t = A.f("hm_transient", P); ka = [W.box(A, 300000 + j) for j in range(1000)]; v = W.box(A, 1)
        kb = W.box(B, 400000)
        res = {}; go = threading.Barrier(2)
        def owner():
            go.wait(); n = 0
            for k in ka:
                if A.f("hm_assoc_mut_off", t, k, v) == t: n += 1
            res["a"] = n
        def other():
            go.wait(); res["b"] = traps(lambda: B.f("hm_assoc_mut_off", t, kb, v))
        th = [threading.Thread(target=owner), threading.Thread(target=other)]
        for x in th: x.start()
        for x in th: x.join()
        check("w3: while the owner writes its live transient (1,000 assoc!), the other thread's write TRAPS and every owner write lands (count 1,050)",
              res.get("a") == 1000 and res.get("b", (False,))[0] and A.f("hm_count", t) == 1050,
              f"owner writes {res.get('a')}, other {res.get('b')}, count {A.f('hm_count', t)}")
    if want("w4"):
        Z = World(kpath, (0, 0))
        Cz, Dz = Z.t
        Pz = Z.mkmap(Cz, 10); tz = Cz.f("hm_transient", Pz)
        a, why = traps(lambda: Dz.f("hm_assoc_mut_off", tz, Z.box(Dz, 77), Z.box(Dz, 1)))
        check("w4 BOUND: two instances with no allocator id (0) are one identity -- the second's write to the first's transient does not trap",
              not a and Cz.f("hm_count", tz) == 11, why if a else "")

# ── the bench: in-wasm loops over the kernel's exports ──
BENCH_WAT = """(module
  (import "env" "memory" (memory 1 32768 shared))
  (import "k" "hm_assoc_mut_off" (func $am (param {amparams}) (result i32)))
  (import "k" "vec_conj_lin" (func $cl (param i32 i32) (result i32)))
  (import "k" "vec_create" (func $vc (result i32)))
  (import "k" "vec_transient" (func $vt (param i32) (result i32)))
  (import "k" "vec_push_mut_spill" (func $vp (param i32 i32) (result i32)))
  (import "k" "vec_persistent" (func $vpe (param i32) (result i32)))
  (func (export "assoc") (param $t i32) (param $keys i32) (param $n i32) (param $v i32) (result i32)
    (local $i i32) (local $bad i32)
    (block $d (loop $l
      (br_if $d (i32.ge_u (local.get $i) (local.get $n)))
      (if (i32.lt_s (call $am (local.get $t) (i32.load (i32.add (local.get $keys) (i32.shl (local.get $i) (i32.const 2)))) (local.get $v){amextra})
                    (i32.const 0))
        (then (local.set $bad (i32.add (local.get $bad) (i32.const 1)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (local.get $bad))
  (func (export "conjlin") (param $n i32) (param $v i32) (result i32)
    (local $i i32) (local $r i32)
    (local.set $r (call $vc))
    (block $d (loop $l
      (br_if $d (i32.ge_u (local.get $i) (local.get $n)))
      (drop (call $cl (local.get $r) (local.get $v)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (local.get $r))
  (func (export "tvec") (param $reps i32) (param $slot i32) (result i32)
    (local $i i32) (local $j i32) (local $t i32) (local $bad i32)
    (block $d (loop $l
      (br_if $d (i32.ge_u (local.get $i) (local.get $reps)))
      (local.set $t (call $vt (i32.const 0)))
      (local.set $j (i32.const 0))
      (block $dj (loop $lj
        (br_if $dj (i32.ge_u (local.get $j) (i32.const 32)))
        (if (i32.ne (call $vp (local.get $t) (local.get $slot)) (local.get $t)) (then (local.set $bad (i32.add (local.get $bad) (i32.const 1)))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $lj)))
      (drop (call $vpe (local.get $t)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (local.get $bad))
)"""

def bench(kpath, tag):
    W = World(kpath, (1,)); A = W.t[0]
    arity = len(W.mod.exports[[e.name for e in W.mod.exports].index("hm_assoc_mut_off")].type.params)
    wat = BENCH_WAT.format(amparams=" ".join(["i32"] * arity), amextra=" (i32.const 1)" if arity == 4 else "")
    d = tempfile.mkdtemp(prefix="tobench.")
    open(os.path.join(d, "b.wat"), "w").write(wat)
    subprocess.run(["wat2wasm", "--enable-threads", os.path.join(d, "b.wat"), "-o", os.path.join(d, "b.wasm")], check=True)
    bm = w.Module.from_file(W.eng, os.path.join(d, "b.wasm"))
    L = w.Linker(W.eng); L.define(A.store, "env", "memory", W.mem)
    for n in ("hm_assoc_mut_off", "vec_conj_lin", "vec_create", "vec_transient", "vec_push_mut_spill", "vec_persistent"):
        L.define(A.store, "k", n, A.ex[n])
    b = L.instantiate(A.store, bm).exports(A.store)
    v = W.box(A, 1); slot = W.slot(A, v)
    P = A.f("hm_create")
    CH = 2500
    chunks = []
    for c in range(8):                         # 8 chunks of 2,500 key boxes (a class-14 block holds 2,560 offsets)
        arr = A.f("alloc_block", 14)
        for j in range(CH): ctypes.c_int32.from_address(W.base + arr + 4 * j).value = W.box(A, 1000000 + c * CH + j)
        chunks.append(arr)
    rows = {}
    def best(fn, n, reps=3):
        ts = []
        for _ in range(reps):
            t0 = time.perf_counter(); r = fn(); ts.append(time.perf_counter() - t0)
        return min(ts) * 1e9 / n, r
    def assoc_all():
        t = A.f("hm_transient", P); bad = 0
        for arr in chunks: bad += b["assoc"](A.store, t, arr, CH, v)
        return bad
    rows["map assoc! (hm_assoc_mut_off, 20,000 keys into one transient)"] = best(assoc_all, 8 * CH)
    rows["linear conj (vec_conj_lin, 20,000 pushes onto one root)"] = best(lambda: b["conjlin"](A.store, 20000, v), 20000)
    rows["vector conj! (vec_transient + 32 vec_push_mut_spill + vec_persistent), per push"] = best(lambda: b["tvec"](A.store, 600, slot), 600 * 32)
    print(f"== bench {tag} ({os.path.basename(kpath)}; hm_assoc_mut_off arity {arity})", flush=True)
    for name, (ns, r) in rows.items(): print(f"   {name:86s} {ns:9.1f} ns/op  (answer {r})", flush=True)
    return rows

def main():
    args = sys.argv[1:]
    def opt(flag):
        if flag in args:
            i = args.index(flag); v = args[i + 1]; del args[i:i + 2]; return v
        return None
    base = opt("--base"); only = set((opt("--only") or "").split(",")) - {""}
    do_bench = "--bench" in args
    if do_bench: args.remove("--bench")
    kpath = args[0] if args else os.path.join(KDIR, "kernel.wasm")
    want = lambda n: not only or n in only
    probe = World(kpath, (1,))
    if probe.t[0].has("tally_transient_guard"):
        W = World(kpath, (1, 2, 0))
        map_checks(W, want)
        vec_checks(World(kpath, (1, 2, 0)), want)
        lin_checks(World(kpath, (1, 2, 0)), want)
        u10_checks(kpath, want)
    else:
        print(f"(kernel {kpath} carries no tally_transient_guard: the protocol checks are skipped; bench only)", flush=True)
    if do_bench:
        if base: bench(base, "BASE")
        bench(kpath, "THIS")
        if base: bench(base, "BASE (again, interleaved)")
    n = sum(results)
    print(f"KERNEL-TRANSIENT-OWNER: {n}/{len(results)} PASS (kernel {os.path.basename(kpath)})", flush=True)
    sys.exit(0 if n == len(results) else 1)

if __name__ == "__main__":
    main()
