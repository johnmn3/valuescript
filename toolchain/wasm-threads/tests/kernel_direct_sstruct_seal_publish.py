#!/usr/bin/env python3
"""K2 kernel-direct: THE PENDING-STRUCT SEAL IS PUBLISHED, NOT TORN (tooling, not product code).

STATUS-CLOJURE-RUNTIME.md entry 5 B (2), the audit's KA-6 (eve.vs _sst_is_pending / sstruct_seal_pending). A slab struct
is PENDING from birth and sealed at its first image read (eve.vs K6b): the digest is stored into the block's own SHA field
(EXTCID_SHA_OFF 32, 32 B). The shipped kernel stores it as 32 plain byte stores (sha256_stream_final -> write_be32) and a
reader's pending test is `_sha32_zero`: "sealed" the moment ANY byte is non-zero. A reader on another thread that lands
between the first store and the last sees a half-written digest as sealed and _slot_image's tier 1 copies the torn bytes
into its parent slot for ever (a wrong content address; eve_seal_eq false negatives).

The fix publishes the digest: words 1..3 are stored first, word 0 LAST with one atomic i64 store, and the pending test
reads word 0 atomically — a struct whose word 0 is still zero is pending, whatever its tail holds, and the reader seals it
itself (the same bytes). The rows read the kernel through its exports only, one instance over one shared memory (the
sstruct_tuple rig's harness). A twin struct of equal content gives the digest D every image must equal.

  p1  torn tail: SHA = [0][D words 1..3] — the state a reader can see while the fixed writer stores (the head last); the
      struct must still read as pending and its image via slot_store_root must be D. Shipped: _sha32_zero answers "not
      pending", tier 1 copies the torn bytes -> FAIL.
  p2  control, sealed: SHA = D written whole -> the image is D (copied, not re-sealed: the own SHA stays D)
  p3  control, pristine: a never-imaged struct images to D and its own SHA field reads D after
  p4  control, idempotent + distinct: imaging twice gives D twice; a struct of other content images to another digest

usage: kernel_direct_sstruct_seal_publish.py [<kernel.wasm>] [--only p1,p2]
Prints PASS/FAIL per row and `KERNEL-SSTRUCT-SEAL-PUBLISH: n/m PASS`; exit 0 only when all pass."""
import ctypes, os, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):   # wasmtime-py wraps a SharedMemory pointer twice (vs/term/hosts/wasmtime/vs-mesh)
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))
SHA_OFF, SHA_SIZE = 32, 32          # extcid.vs EXTCID_SHA_OFF / EXTCID_SHA_SIZE
results = []

class K:
    """one kernel instance over a fresh shared memory"""
    def __init__(self, kpath):
        c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
        self.eng = w.Engine(c); self.mod = w.Module.from_file(self.eng, kpath)
        self.mem = w.SharedMemory(self.eng, w.MemoryType(w.Limits(2048, 32768), shared=True))
        self.store = w.Store(self.eng)
        L = w.Linker(self.eng); L.define(self.store, "env", "memory", self.mem)
        self.ex = L.instantiate(self.store, self.mod).exports(self.store)
        self.base = ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
        for i in range(32): ctypes.c_uint8.from_address(self.base + 592 + i).value = os.urandom(1)[0]   # the slab's salt
        self.f("alloc_set_current_thread_id", 1)
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def st(self, off, v): ctypes.c_uint32.from_address(self.base + off).value = v & 0xffffffff
    def rd(self, off, n): return bytes((ctypes.c_uint8 * n).from_address(self.base + off))
    def wr(self, off, b): ctypes.memmove(self.base + off, b, len(b))
    def put(self, text):
        b = self.f("alloc_block", 6); assert b > 0, b
        ctypes.memmove(self.base + b, text, len(text)); return b
    def shape(self, keys, types):
        sig = "|".join("%s:%d" % (k, t) for k, t in zip(keys, types)).encode()
        sb, kb = self.put(sig), self.put("".join(keys).encode())
        kt, tt = self.f("alloc_block", 6), self.f("alloc_block", 6)
        for i in range(len(keys)):
            self.st(kt + 8 * i, kb + i); self.st(kt + 8 * i + 4, 1); self.st(tt + 4 * i, types[i])
        return self.f("shape_register", sb, len(sig), len(keys), kt, tt)
    def mk(self, sh, vals):
        """a struct of four doubles (stride 40: 296 B, class 7, so tier 1's asize >= 288 bound holds)"""
        b = self.f("struct_alloc", sh, 0)
        assert b > 0, b
        for i, v in enumerate(vals): self.f("struct_put_f64", b, i, v)
        return b
    def image(self, child):
        """the child's image as a parent slot stores it (slot_store_root: no defer flag)"""
        s = self.f("alloc_block", 4); assert s > 0, s
        self.f("slot_store_root", s, child)
        return self.rd(s + SHA_OFF, SHA_SIZE)
    def sha(self, blk): return self.rd(blk + SHA_OFF, SHA_SIZE)

def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)

VALS, OTHER = [1.0, 2.0, 3.0, 4.0], [5.0, 6.0, 7.0, 8.0]
Z = bytes(SHA_SIZE)

def setup():
    k = K(KP)
    sh = k.shape(["a", "b", "c", "d"], [2, 2, 2, 2])
    D = k.image(k.mk(sh, VALS))          # the twin's digest: the content seal every image of this content must equal
    assert D != Z, "the twin imaged to the zero SHA: no struct seal in this kernel (K6b absent)"
    return k, sh, D

def p1():
    k, sh, D = setup()
    x = k.mk(sh, VALS)
    k.wr(x + SHA_OFF, Z[:8] + D[8:])    # the torn tail: words 1..3 stored, word 0 not yet
    img = k.image(x)
    own = k.sha(x)
    check("p1 a struct with SHA [0][tail] is still pending: its image is the whole digest",
          img == D and own == D,
          "image %s%s, own SHA after %s%s, D %s" % (img[:6].hex(), " (torn: head zero)" if img[:8] == Z[:8] else "",
                                                    own[:6].hex(), "" if own == D else " != D", D[:6].hex()))

def p2():
    k, sh, D = setup()
    x = k.mk(sh, VALS)
    k.wr(x + SHA_OFF, D)
    img = k.image(x)
    check("p2 control: a sealed struct (SHA = D) images to D", img == D and k.sha(x) == D,
          "image %s D %s" % (img[:6].hex(), D[:6].hex()))

def p3():
    k, sh, D = setup()
    x = k.mk(sh, VALS)
    before = k.sha(x)
    img = k.image(x)
    check("p3 control: a pristine (zero-SHA) struct images to D and carries D after", before == Z and img == D and k.sha(x) == D,
          "before %s, image %s, after %s" % ("zero" if before == Z else before[:6].hex(), img[:6].hex(), k.sha(x)[:6].hex()))

def p4():
    k, sh, D = setup()
    x, y = k.mk(sh, VALS), k.mk(sh, OTHER)
    i1, i2, iy = k.image(x), k.image(x), k.image(y)
    check("p4 control: imaging twice is idempotent; other content images to another digest",
          i1 == D and i2 == D and iy != D and iy != Z, "x %s %s, y %s" % (i1[:6].hex(), i2[:6].hex(), iy[:6].hex()))

CHECKS = {"p1": p1, "p2": p2, "p3": p3, "p4": p4}

def main():
    global KP
    a = sys.argv[1:]
    only = None
    if "--only" in a:
        i = a.index("--only"); only = a[i + 1].split(","); del a[i:i + 2]
    KP = a[0] if a else os.path.join(KDIR, "kernel.wasm")
    print("kernel %s" % KP, flush=True)
    for n, fn in CHECKS.items():
        if only and n not in only: continue
        try: fn()
        except Exception as e:
            check(n + " (raised)", False, (str(e).strip().splitlines() or [repr(e)])[-1][:200])
    print("KERNEL-SSTRUCT-SEAL-PUBLISH: %d/%d PASS" % (sum(results), len(results)), flush=True)
    sys.exit(0 if results and all(results) else 1)

if __name__ == "__main__":
    main()
