#!/usr/bin/env python3
"""c-speed U2.0 K6 kernel-direct: THE STRUCT-TUPLE KERNEL ITEMS (tooling, not product code).

Brief docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md §3 K6 table (:819-833); PLAN.md §2.B "The type at the
door" (vs/bench/runs-2026-11-05/cspeed/PLAN.md:184-267). Every case runs on the built kernel.wasm (one instance, one
shared memory, allocator id 1 -- the pscr_backstop / transient_owner rigs' harness), through its exports only. Each case
prints one line

    RESULT <name> RED|GREEN|NOT-YET <what it read>

  RED      the current kernel answers the OLD thing (the item's red, before U2.1's rebuild)
  GREEN    the current kernel answers the target (a pin: the item needs no change, or the change has landed)
  NOT-YET  the operation does not exist yet; the line says what is missing

Cases (a struct block is: own header +0..255, tag T_SSTRUCT 0x1A @+256, flags @+257, pad, shape @+260, fields @+264+8i):

  code5_alloc_flags    sstruct.vs code 5 (PLAN.md:190-196): register the one-field shape "a:5" and read it back
                       (target: field type 5, field offset 8, stride 16 -- an 8-byte int64 -- and exports struct_get_i64 /
                       struct_put_i64); struct_alloc it and read the header back (tag, flags @+257, shape @+260). The
                       flags operand of PLAN.md:223 (`rt-struct-alloc-t` gains one; the tuple's flags 0x40 / 0x80|n at
                       +257) is read as struct_alloc's parameter count in the kernel and sst_alloc_t's parameter list in
                       program_runtime.vs.
  pending_seal         eve.vs _slot_image (:4112-4181), PLAN.md:228-231 and B-1.0 (:243): a struct of 296 B (shape
                       "a:2|b:2|c:2|d:2", four doubles, stride 40, so asize >= 288 and tier 1 applies) is stored into a
                       slot by slot_store_root; the slot's digest band (+32, 32 B) is the child's image. Target: the
                       image is the struct's content seal -- non-zero, equal for equal content, different for different
                       content. Red: no seal runs on a struct, so every struct's image is the zero SHA.
  seq_root_kind_tuple  eve.vs _seq_root_kind (:4544), PLAN.md:215: a tuple (the struct with flags 0x40, and with 0x84)
                       must answer 0 -- not a vector root (1), not a map root (2). _seq_root_kind is private, so it is
                       read through eve_seal_eq (:4598-4602, which returns -1 at once for kind 0): the control is two
                       equal sealed vectors, which answer 1.
  seq_root_kind_lineview  the line view (brief §2.4; census u2/lineview-census.tsv:54, D1 at :150): its typekey frame must
                       answer 0. The line view is U2.2's type; the rig looks for its typekey or constructor in the
                       kernel's exports and in program_runtime.vs, and answers NOT-YET when neither exists.

usage: kernel_direct_sstruct_tuple.py [<kernel.wasm>] [--only code5_alloc_flags,pending_seal,...]
Prints the RESULT lines and `KERNEL-SSTRUCT-TUPLE: g GREEN, r RED, n NOT-YET`; exit 0 only when every case is GREEN."""
import ctypes, os, re, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):   # wasmtime-py wraps a SharedMemory pointer twice (vs/term/hosts/wasmtime/vs-mesh)
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))
PR_VS = os.path.join(KDIR, "program_runtime.vs")
T_SSTRUCT, TAG_OFF, FLAGS_OFF, SHAPE_OFF = 0x1A, 256, 257, 260
SHA_OFF, SHA_SIZE = 32, 32          # extcid.vs EXTCID_SHA_OFF / EXTCID_SHA_SIZE (a slot's digest band, a block's own SHA)
STATUS = []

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
        self.names = {e.name for e in self.mod.exports}
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def nparams(self, n): return len(self.ex[n].type(self.store).params)
    def ld(self, off): return ctypes.c_uint32.from_address(self.base + off).value
    def ld8(self, off): return ctypes.c_uint8.from_address(self.base + off).value
    def st(self, off, v): ctypes.c_uint32.from_address(self.base + off).value = v & 0xffffffff
    def st8(self, off, v): ctypes.c_uint8.from_address(self.base + off).value = v & 0xff
    def stf(self, off, v): ctypes.c_double.from_address(self.base + off).value = v
    def rd(self, off, n): return bytes((ctypes.c_uint8 * n).from_address(self.base + off))
    def put(self, text):
        b = self.f("alloc_block", 6); assert b > 0, b
        ctypes.memmove(self.base + b, text, len(text)); return b
    def shape(self, keys, types):
        """shape_register of the sorted-as-given keys (single-letter) with the given type codes; the signature the
        caller (the .vs wrapper) builds: "k:type|k:type" """
        sig = "|".join("%s:%d" % (k, t) for k, t in zip(keys, types)).encode()
        sb, kb = self.put(sig), self.put("".join(keys).encode())
        kt, tt = self.f("alloc_block", 6), self.f("alloc_block", 6)
        for i in range(len(keys)):
            self.st(kt + 8 * i, kb + i); self.st(kt + 8 * i + 4, 1); self.st(tt + 4 * i, types[i])
        return self.f("shape_register", sb, len(sig), len(keys), kt, tt)
    def box(self, v):
        b = self.f("alloc_block", 3); assert b > 0, b
        self.f("eve_int32_cid", b); self.st(b + 16, v); return b
    def slot_of(self, child):
        s = self.f("alloc_block", 4); assert s > 0, s
        self.f("slot_store_root", s, child); return s
    def salloc(self, sh, flags=0):
        """struct_alloc: [shape flags] since U2.1 K6a (the constructor writes the flags byte @+257), [shape] before it
        (the flags byte then written 0 by struct_alloc and, for a tuple, stored by the rig after)"""
        if self.nparams("struct_alloc") >= 2: return self.f("struct_alloc", sh, flags)
        b = self.f("struct_alloc", sh)
        if flags: self.st8(b + FLAGS_OFF, flags)
        return b

def say(name, status, what):
    STATUS.append(status)
    print("RESULT %s %s %s" % (name, status, what), flush=True)

def code5_alloc_flags():
    k = K(KP)
    sh = k.shape(["a"], [5])
    if sh <= 0:
        say("code5_alloc_flags", "RED", "shape_register of \"a:5\" answered %d (no shape record)" % sh); return
    n, stride = k.f("shape_count", sh), k.f("shape_stride", sh)
    ft, fo = k.f("shape_field_type", sh, 0), k.f("shape_field_off", sh, 0)
    na = k.nparams("struct_alloc")
    FL = 0x81                                                     # a uniform tuple of one Long (PLAN.md §2.B 2: 0x80|n)
    blk = k.f("struct_alloc", sh, FL) if na >= 2 else k.f("struct_alloc", sh)
    hdr = "tag@256=0x%02X flags@257=0x%02X shape@260=%d(%s)" % (k.ld8(blk + TAG_OFF), k.ld8(blk + FLAGS_OFF),
            k.ld(blk + SHAPE_OFF), "ok" if k.ld(blk + SHAPE_OFF) == sh else "WRONG")
    missing = [n_ for n_ in ("struct_get_i64", "struct_put_i64") if n_ not in k.names]
    rt = None                                                     # the i64 round trip, once both exports exist
    if not missing:
        V = -(1 << 40) - 7
        k.f("struct_put_i64", blk, 0, V)
        raw = int.from_bytes(k.rd(blk + 264, 8), "little", signed=True)
        rt = (k.f("struct_get_i64", blk, 0), raw)
        if rt != (V, V): missing.append("the i64 round trip (put %d, got %d, raw @+264 %d)" % (V, rt[0], rt[1]))
    if na >= 2 and k.ld8(blk + FLAGS_OFF) != FL: missing.append("the flags operand written @+257 (0x%02X, want 0x%02X)"
                                                                 % (k.ld8(blk + FLAGS_OFF), FL))
    pr = open(PR_VS).read()
    m = re.search(r"\(wasm/defn sst_alloc_t \{:export \"prog:vs\.core/rt-struct-alloc-t\"\} \[([^\]]*)\]", pr)
    plist = m.group(1) if m else "?"
    pr_flags = m is not None and len(m.group(1).split()) >= 4
    miss = list(missing)
    if na < 2: miss.append("a flags operand on struct_alloc (arity %d: shape)" % na)
    if not pr_flags: miss.append("a flags operand on sst_alloc_t (params [%s])" % plist)
    read = ("shape \"a:5\" -> count %d, field type %d, field off %d, stride %d (target 16: int64 @8 + header 8; "
            "ss_type_size(5) is %d B); struct_alloc (arity %d) -> %s; i64 round trip %s; missing: %s"
            % (n, ft, fo, stride, stride - 8, na, hdr, rt, ", ".join(miss) or "none"))
    ok = stride == 16 and fo == 8 and not miss
    say("code5_alloc_flags", "GREEN" if ok else "RED", read)

def pending_seal():
    k = K(KP)
    sh = k.shape(["a", "b", "c", "d"], [2, 2, 2, 2])
    def mk(vals):
        b = k.salloc(sh)
        for i, v in enumerate(vals): k.f("struct_put_f64", b, i, v)
        return b
    A, A2, B = mk([1.0, 2.0, 3.0, 4.0]), mk([1.0, 2.0, 3.0, 4.0]), mk([5.0, 6.0, 7.0, 8.0])
    asz = k.f("eve_block_alloc_size", A) if "eve_block_alloc_size" in k.names else None
    sA, sA2, sB = (k.slot_of(x) for x in (A, A2, B))
    iA, iA2, iB = (k.rd(s + SHA_OFF, SHA_SIZE) for s in (sA, sA2, sB))
    own = k.rd(A + SHA_OFF, SHA_SIZE)
    z = bytes(SHA_SIZE)
    nz = lambda x: x != z
    read = ("struct %s B (stride %d); slot image A=%s A'=%s B=%s; A==A' %s, A==B %s; A's own SHA @+32 %s after the store"
            % (asz if asz is not None else "?", k.f("shape_stride", sh), iA[:6].hex() + ("(zero)" if not nz(iA) else ""),
               iA2[:6].hex() + ("(zero)" if not nz(iA2) else ""), iB[:6].hex() + ("(zero)" if not nz(iB) else ""),
               iA == iA2, iA == iB, "zero" if not nz(own) else own[:6].hex()))
    ok = nz(iA) and nz(iB) and iA == iA2 and iA != iB
    say("pending_seal", "GREEN" if ok else "RED", read)

def seq_root_kind_tuple():
    k = K(KP)
    sh = k.shape(["a", "b", "c", "d"], [2, 2, 2, 2])
    def tup(flags, vals):
        b = k.salloc(sh, flags)
        for i, v in enumerate(vals): k.f("struct_put_f64", b, i, v)
        return b
    # the control: two equal sealed vectors answer 1, so a -1 below is _seq_root_kind's 0, not a probe that always says -1
    def vec(v):
        r = k.f("vec_create"); return k.f("vec_conj", r, k.slot_of(k.box(v)))
    v1, v2 = vec(7), vec(7)
    ctl = ctypes.c_int32(k.f("eve_seal_eq", v1, v2, 1)).value
    out = []
    for name, fl in (("typed 0x40", 0x40), ("uniform 0x84", 0x84)):
        t1, t2 = tup(fl, [1.0, 2.0, 3.0, 4.0]), tup(fl, [1.0, 2.0, 3.0, 4.0])
        tv = ctypes.c_int32(k.f("eve_seal_eq", t1, t2, 1)).value          # tuple, equal tuple
        tx = ctypes.c_int32(k.f("eve_seal_eq", t1, v1, 1)).value          # tuple, vector
        out.append((name, tv, tx, "tag@256=0x%02X" % k.ld8(t1 + TAG_OFF)))
    read = ("control eve_seal_eq(vec,vec equal)=%d (want 1); " % ctl +
            "; ".join("%s %s: eve_seal_eq(t,t')=%d (t,vec)=%d" % (n, tg, a, b) for n, a, b, tg in out) +
            "; T_VEC=0x12 T_SSTRUCT=0x%02X: _seq_root_kind reads the tag at +256 and answers 0 for any tag but T_VEC / T_MAP "
            "(eve.vs:4544-4560), so a tuple answers 0 today" % T_SSTRUCT)
    ok = ctl == 1 and all(a == -1 and b == -1 for _, a, b, _ in out)
    say("seq_root_kind_tuple", "GREEN" if ok else "RED", read)

def seq_root_kind_lineview():
    k = K(KP)
    pr = open(PR_VS).read()
    ex = sorted(n for n in k.names if re.search(r"line[-_]?view|line[-_]?range", n, re.I))
    src = len(re.findall(r"line[-_]?view", pr, re.I))
    srcr = len(re.findall(r"line[-_]?range", pr, re.I))
    if ex or src:
        say("seq_root_kind_lineview", "RED", "the line view exists (exports %s, %d 'line-view' mentions) but this rig has no "
            "constructor to drive it: extend the rig" % (ex, src)); return
    say("seq_root_kind_lineview", "NOT-YET",
        "no line-view typekey, constructor or accessor: 0 kernel exports match line-view/line-range, 0 'line-view' mentions "
        "in program_runtime.vs (%d 'line-range'); the view is U2.2's type (a typekey frame, census D1), so there is no block "
        "to hand _seq_root_kind. Missing: the typekey, its constructor, and the frame's tag. What the rig could pin at "
        "U2.1 is the arm \"answers 0 for the view's frame\" through eve_seal_eq(view, view') = -1" % srcr)

CHECKS = {"code5_alloc_flags": code5_alloc_flags, "pending_seal": pending_seal,
          "seq_root_kind_tuple": seq_root_kind_tuple, "seq_root_kind_lineview": seq_root_kind_lineview}

def main():
    global KP
    a = sys.argv[1:]
    only = None
    if "--only" in a:
        i = a.index("--only"); only = a[i + 1].split(","); del a[i:i + 2]
    KP = a[0] if a else os.path.join(KDIR, "kernel.wasm")
    print("kernel", KP, flush=True)
    for n, fn in CHECKS.items():
        if only and n not in only: continue
        try: fn()
        except Exception as e:
            STATUS.append("RED"); print("RESULT %s RED rig error: %s: %s" % (n, type(e).__name__, str(e).strip()[:200]), flush=True)
    g, r, n = (STATUS.count(x) for x in ("GREEN", "RED", "NOT-YET"))
    print("KERNEL-SSTRUCT-TUPLE: %d GREEN, %d RED, %d NOT-YET" % (g, r, n))
    sys.exit(0 if r == 0 and n == 0 else 1)

if __name__ == "__main__":
    main()
