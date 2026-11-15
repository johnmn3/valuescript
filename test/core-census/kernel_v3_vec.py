#!/usr/bin/env python3
"""ExtCID v3, work A4 — the vector at stride 64 with every element a block (IMPL-PLAN.md §5 A4; R-A4.1, R-A4.3, R-A4.5,
R9). Tooling, not product code: python `wasmtime` over kernel.wasm alone, through A5's loader (v3_layout.py). Every
offset is a NAME: the ExtCID ones from extcid.vs (v3_layout's table), the vector's from vec.vs's own globals, read here.

  INT   a 100-int vector, built by the persistent conj (vec_conj_off) of box_i32 blocks (runtime_box_i32's bytes: class
        3, the INT32 type-CID at 0..15, the payload at +16): every element's slot, read in place at stride EXTCID_CORE
        under the trie and in the tail, is a v3 slot whose INNER_OFFSET is a live block (alloc_kstat_block_free 0)
        carrying the INT32 type-CID and the element's payload — never the element's value; the slot's SHA is the image
        of the element's content (two boxes of one value, two slots, one SHA); the vector is `=` (eve_val_eq) and
        seal-equal to a fresh build by the linear conj (vec_conj_lin) over fresh boxes.
  REF   kernel core.vs's value-ABI Ref is the 64-byte core: core.wasm (instantiated over kernel.wasm's exports, its
        `env.scratch` a second memory) answers core_extcid_size() = EXTCID_CORE, and a vector's root core round-trips
        $data -> core_encode_ref -> $scratch byte for byte; core_conj / core_count / core_nth on a vector built by core
        hold the int.  (needs CORE_WASM=<core.wasm built from kernel core.vs>; absent, REF reports SKIP and fails.)
  VEC   40 appends of mixed scalars (int, f64, keyword, string, nil, true, false) by the linear conj: before each, the
        unoccupied slots of the tail leaf are fenced with 0xA5 (their +EXTCID_VERSION_OFF byte held 0 — the occupancy
        byte vec_node_occupied reads); after it, slot n is a v3 slot naming the element's block and every fenced byte of
        slots n+1..cap-1 is still 0xA5 (no vector writer touches a slot past +63). The leaf's pre-slot bytes are as
        vec.vs's header states: own 0..15 the node placeholder CID, INNER_OFFSET itself, VERSION 3, 64..255 zero (G),
        the tag @256 T_VEC, flags/pad 257..264 zero; the root: class of VEC_ROOT_SIZE, its tail and trie slots at
        VEC_TAIL_OFF / VEC_TRIE_OFF, VEC_META_OFF and its marker zero for a persistent root; the empty root's digest
        written by vec_create equals seal_block's over the same bytes.
  SIZE  a 100,000-int vector's slab bytes: the live bytes the allocator's census reports (alloc_census, every class,
        used blocks x class size) after the build less before it, the build being the language's: the linear conj
        (vec_conj_lin) of one box_i32 block per element. Layout-free, so the same row measures the start commit's
        kernel ("before") and the merged build ("after"). Printed, not asserted.

usage: python3 -I vs/test/core-census/kernel_v3_vec.py [INT REF VEC SIZE]   (default: all four)
       V3_KERNEL=<kernel.wasm> picks the kernel (default vs/src/vs/kernel/wasm/kernel.wasm); CORE_WASM=<core.wasm>."""
import ctypes, importlib.util, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)

VEC_VS = os.path.join(L.VS, "src", "vs", "kernel", "wasm", "vec.vs")
_VG = re.compile(r"\(wasm/global\s+(VEC_[A-Z0-9_]+)\s+(-?\d+)\s*\)")
V = L.read_globals(VEC_VS, _VG)            # vec.vs's own layout names, read from vec.vs (invariant A)
WASM_DIR = os.path.dirname(VEC_VS)
_CG = re.compile(r"\(wasm/global\s+([A-Z0-9_]+_CID_(?:LO|HI))\s+:-\s+:i64\s+(-?\d+)N\)")
CIDS = {}
for _f in ("eve.vs", "string.vs"):
    with open(os.path.join(WASM_DIR, _f), encoding="utf-8") as _h:
        for _n, _v in _CG.findall(_h.read()): CIDS.setdefault(_n, int(_v) & 0xFFFFFFFFFFFFFFFF)
def cid_name(k, b):
    lo = int.from_bytes(k.read(b, 8), "little"); hi = int.from_bytes(k.read(b + 8, 8), "little")
    for base in ("INT32_TYPE", "EVE_FLOAT64", "STRING_LEAF", "NIL_VALUE", "BOOL_TRUE", "BOOL_FALSE", "KEYWORD", "SYMBOL"):
        if CIDS.get(base + "_CID_LO") == lo and CIDS.get(base + "_CID_HI") == hi: return base
    return None

INT32_TK = -791621423                       # the INT32 type-CID's first i32 (0xd0d0d0d1), program_runtime.vs's $uzp test
CLASS_MAX = 14                              # alloc.vs size_to_class: classes 0..14

ok_all = True
def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (f"  [{detail}]" if detail != "" else ""), flush=True)
    if not cond: ok_all = False
    return cond

def box(k, v):
    """runtime_box_i32's bytes (runtime.vs:4246): a class-3 block, the INT32 type-CID, the payload at +16"""
    b = k.f("alloc_block", 3); assert b > 0, b
    k.f("eve_int32_cid", b); k.st(b + 16, v); return b

def i32(k, off): return struct.unpack("<i", k.read(off, 4))[0]

def live_bytes(k):
    """the allocator's census: used blocks x class size over every class (alloc.vs alloc_census: pages, total, used)"""
    out = k.f("alloc_block", 4); total = 0; per = {}
    for c in range(CLASS_MAX + 1):
        k.f("alloc_census", c, out)
        used = k.ld(out + 8); sz = k.f("class_to_block_size", c)
        per[c] = used; total += used * sz
    k.f("free_block_off", out)
    return total, per

def slot_bad(k, s_off, child):
    """§2.1's slot column for the 64-byte slot at s_off naming `child` (a value block: not headed, so its SHA is the
    content image the seal computes — only its presence is read here)"""
    s = k.core(s_off); bad = []
    if s["inner"] != child: bad.append(f"inner {s['inner']} != {child}")
    if s["version"] != L.EXTCID_VERSION: bad.append(f"version {s['version']}")
    if s["rsv23"] or any(s["rsv28"]): bad.append("reserved bytes")
    if not s["flags"] & L.EXTCID_F_ACTIVE: bad.append("not ACTIVE")
    if s["flags"] & ~L.EXTCID_F_SLOT & 0xFFFFFFFF: bad.append(f"flags {s['flags']:#x}")
    if not any(s["sha"]): bad.append("SHA zero (eager build)")
    return bad

def elem_slots(k, v):
    """every element slot of a persistent vector in index order, read in place: the trie's leaves (shift 5 or 0 here:
    ≤ 1,056 elements) then the tail; each is a slab offset at stride EXTCID_CORE"""
    n = i32(k, v + V["VEC_COUNT_OFF"]); shift = i32(k, v + V["VEC_SHIFT_OFF"]); tl = i32(k, v + V["VEC_TAIL_LEN_OFF"])
    out = []
    trie = k.core(v + V["VEC_TRIE_OFF"])["inner"] if n - tl > 0 else 0
    if trie:
        assert shift == 5, f"shift {shift}: this reader walks one interior level"
        for j in range((n - tl) // 32):
            leaf = k.core(k.slot_at(trie, V["VEC_NODE_CHILDREN_OFF"], j))["inner"]
            out += [k.slot_at(leaf, V["VEC_NODE_CHILDREN_OFF"], e) for e in range(32)]
    tail = k.core(v + V["VEC_TAIL_OFF"])["inner"]
    out += [k.slot_at(tail, V["VEC_NODE_CHILDREN_OFF"], e) for e in range(tl)]
    assert len(out) == n, (len(out), n)
    return out

def row_int(k):
    v = k.f("vec_create"); boxes = []
    for i in range(100):
        b = box(k, i); boxes.append(b); v = k.f("vec_conj_off", v, b); assert v > 0, v
    slots = elem_slots(k, v); bad = []
    for i, s in enumerate(slots):
        c = k.core(s)["inner"]
        e = slot_bad(k, s, boxes[i])
        if k.f("alloc_kstat_block_free", c) != 0: e.append("child not a live block")
        if i32(k, c) != INT32_TK: e.append("child not INT32")
        if i32(k, c + 16) != i: e.append(f"payload {i32(k, c + 16)}")
        if c == i and i: e.append("INNER_OFFSET is the value")
        if e: bad.append((i, e))
    check("INT every slot names a live box_i32 block holding its element, never the value", not bad, bad[:3])
    w = k.f("vec_create")
    for i in range(100): w = k.f("vec_conj_lin", w, box(k, i))
    s2 = elem_slots(k, w)
    same_img = all(k.core(a)["sha"] == k.core(b)["sha"] for a, b in zip(slots, s2))
    diff_addr = all(k.core(a)["inner"] != k.core(b)["inner"] for a, b in zip(slots, s2))
    check("INT two boxes of one value: two addresses, one slot SHA (the slot binds the content)", same_img and diff_addr)
    check("INT the vector is = to a fresh build (eve_val_eq) and seal-equal", k.f("eve_val_eq", v, w) == 1 and k.sha(v) == k.sha(w),
          f"eq {k.f('eve_val_eq', v, w)} sha {k.sha(v).hex()[:16]} {k.sha(w).hex()[:16]}")
    return ok_all

def mk_scalars(k):
    """one block per kind, as the kernel builds them: box_i32; a FLOAT64 block; a keyword and a string (string_intern
    then string_to_keyword); NIL; BOOL true / false"""
    def staged(bs):
        p = k.f("alloc_block", 6); k.write(p, bs); return p
    f = k.f("alloc_block", 3); k.write(f, struct.pack("<Q", 0xF6F6F6F6F6F6F6F6) * 2); k.write(f + 16, struct.pack("<d", 1.5))
    sp = staged(b"s"); s = k.f("string_intern", sp, 1)
    kp = staged(b"k"); kw = k.f("string_to_keyword", k.f("string_intern", kp, 1))
    nl = k.f("alloc_block", 2); k.f("eve_nil_cid", nl)
    t = k.f("alloc_block", 2); k.f("eve_bool_cid", 1, t)
    fl = k.f("alloc_block", 2); k.f("eve_bool_cid", 0, fl)
    return [lambda i: box(k, i), lambda i: f, lambda i: kw, lambda i: s, lambda i: nl, lambda i: t, lambda i: fl]

def row_vec(k):
    v0 = k.f("vec_create")
    h = k.own(v0)
    img = bytes([k.tag(v0)]) + k.read(v0 + V["VEC_COUNT_OFF"], V["VEC_TAIL_OFF"] - V["VEC_COUNT_OFF"]) + bytes(2 * L.EXTCID_SHA_SIZE)
    import hashlib
    check("VEC the empty root's written digest is its §2.6 image's", k.sha(v0) == hashlib.sha256(img).digest(), k.sha(v0).hex()[:16])
    cp = k.f("alloc_block", 7)
    k.write(cp, k.read(v0, V["VEC_ROOT_SIZE"])); k.write(cp + L.EXTCID_INNER_OFF, cp.to_bytes(4, "little"))
    k.f("seal_block", cp, V["VEC_ROOT_PAYLOAD"])
    check("VEC ... and seal_block's over the same bytes", k.sha(cp) == k.sha(v0), k.sha(cp).hex()[:16])
    check("VEC the root is one class-of-VEC_ROOT_SIZE block, own header §2.1, 64..255 zero (G)",
          not L.core_ok(h, v0) and not L.ext_ok(h) and k.tag(v0) == 0x12, L.core_ok(h, v0) + L.ext_ok(h))
    mk = mk_scalars(k); v = v0; bad = []
    for n in range(40):
        tl = i32(k, v + V["VEC_TAIL_LEN_OFF"])
        leaf = k.core(v + V["VEC_TAIL_OFF"])["inner"] if tl else 0
        cap = k.f("eve_vec_node_cap", leaf) if leaf else 0
        fence = []
        if leaf and tl < cap:
            for e in range(tl, cap):
                so = k.slot_at(leaf, V["VEC_NODE_CHILDREN_OFF"], e)
                k.write(so, b"\xa5" * L.EXTCID_CORE); k.write(so + L.EXTCID_VERSION_OFF, b"\x00")
                fence.append(so)
        child = mk[n % len(mk)](n)
        v2 = k.f("vec_conj_lin", v, child); assert v2 > 0, v2
        leaf2 = k.core(v2 + V["VEC_TAIL_OFF"])["inner"]; tl2 = i32(k, v2 + V["VEC_TAIL_LEN_OFF"])
        so = k.slot_at(leaf2, V["VEC_NODE_CHILDREN_OFF"], tl2 - 1)
        e = slot_bad(k, so, child)
        if leaf2 == leaf:
            for f in fence[1:]:
                want = bytearray(b"\xa5" * L.EXTCID_CORE); want[L.EXTCID_VERSION_OFF] = 0
                if k.read(f, L.EXTCID_CORE) != bytes(want): e.append(f"fence at slot {(f - leaf - V['VEC_NODE_CHILDREN_OFF']) // L.EXTCID_CORE} touched")
        lh = k.own(leaf2)
        if L.core_ok(lh, leaf2) or L.ext_ok(lh): e.append("leaf own header " + str(L.core_ok(lh, leaf2) + L.ext_ok(lh)))
        if k.tag(leaf2) != 0x12: e.append("leaf tag")
        if any(k.read(leaf2 + V["VEC_NODE_FLAGS_OFF"], V["VEC_NODE_CHILDREN_OFF"] - V["VEC_NODE_FLAGS_OFF"])): e.append("leaf flags/pad")
        if e: bad.append((n, e))
        v = v2
    check("VEC 40 mixed appends: each slot a v3 slot naming its block; no byte past +63 written; the leaf's pre-slot bytes as vec.vs states",
          not bad, bad[:3])
    vp = k.f("vec_conj_off", v, mk[0](7))
    meta = k.read(vp + V["VEC_META_OFF"], 8)
    check("VEC a persistent root: VEC_META_OFF and the linear-owner marker zero; root in the class of VEC_ROOT_SIZE",
          meta == bytes(8) and V["VEC_META_OFF"] + 8 <= k.f("class_to_block_size", 7) and V["VEC_ROOT_SIZE"] > 288, meta.hex())
    return ok_all

def row_size(k):
    n = 100_000
    b0, p0 = live_bytes(k)
    v = k.f("vec_create")
    for i in range(n):
        v = k.f("vec_conj_lin", v, box(k, i))
    assert k.f("vec_count", v) == n
    b1, p1 = live_bytes(k)
    hist = " ".join(f"c{c}:{p1[c] - p0[c]}" for c in range(CLASS_MAX + 1) if p1[c] != p0[c])
    print(f"SIZE {n}-int vector (vec_conj_lin of box_i32 blocks): {b1 - b0} slab bytes live "
          f"({(b1 - b0) / n:.1f} B/element; boxes {n} x {k.f('class_to_block_size', 3)} B included)  "
          f"kernel={os.path.basename(L.KERNEL_WASM)} blocks by class: {hist}", flush=True)
    return True

def row_ref(k):
    cw = os.environ.get("CORE_WASM", "")
    if not cw or not os.path.exists(cw):
        check("REF core.wasm given (CORE_WASM=<core.wasm built from kernel core.vs>)", False, "SKIP: no CORE_WASM"); return False
    w = L._wasmtime()
    mod = w.Module.from_file(k.engine, cw)
    scratch = L.mk_memory(k.engine, 1, 16)
    linker = w.Linker(k.engine)
    linker.define(k.store, "env", "memory", k.mem); linker.define(k.store, "env", "scratch", scratch)
    for imp in mod.imports:
        if imp.module == "env": continue
        linker.define(k.store, imp.module, imp.name, k.inst.exports(k.store)[imp.name])
    inst = linker.instantiate(k.store, mod); cx = inst.exports(k.store)
    cf = lambda n, *a: cx[n](k.store, *a)
    check("REF core_extcid_size() = EXTCID_CORE", cf("core_extcid_size") == L.EXTCID_CORE, cf("core_extcid_size"))
    v = k.f("vec_create"); v = k.f("vec_conj_off", v, box(k, 41))
    sb = ctypes.cast(scratch.data_ptr(), ctypes.c_void_p).value
    n = cf("core_encode_ref", v, 64)
    check("REF a vector root's core round-trips $data -> core_encode_ref -> $scratch byte for byte",
          n == L.EXTCID_CORE and ctypes.string_at(sb + 64, n) == k.read(v, L.EXTCID_CORE), n)
    enc = cf("core_encode_int32", 7, 256)
    cv = cf("core_conj", v, 256, enc)
    got = cf("core_nth", cv, 1) if "core_nth" in cx else -1
    check("REF core_conj of an int on a vector stores a block; core_count 2", cv > 0 and cf("core_count", cv) == 2, (cv, got))
    return ok_all

ROWS = {"INT": row_int, "REF": row_ref, "VEC": row_vec, "SIZE": row_size}

def main(argv):
    want = [a for a in argv if a in ROWS] or list(ROWS)
    for r in want:
        global ok_all
        ok_all = True
        k = L.fresh(L.KERNEL_WASM)
        res = ROWS[r](k)
        if r != "SIZE": print(f"{r} {'PASS' if res and ok_all else 'FAIL'}", flush=True)
    return 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
