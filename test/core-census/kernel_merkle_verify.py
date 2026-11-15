#!/usr/bin/env python3
"""MD-2, the reject-on-load verifier's gate (tooling, not product code): python `wasmtime` over kernel.wasm alone, the
harness of vs/test-xfail/retirement-epochs/kernel_direct.py, and MD-0's tree builders (kernel_merkle_canon.py beside
it). The brief is docs/merkle/lanes/MD-build-lanes-2026-10-19.md §MD-2; the report
docs/merkle/lanes/MD-2-report-2026-10-19.md.

The verifier is eve_check_canonical(b, mode) and its two whole-tree forms hm_check_canonical(root) /
vec_check_canonical(root) (hamt.vs THE CANONICAL-FORM VERIFIER, vec.vs's twin): 0, or the first rule a tree breaks as
a reason code (REASONS below); eve_block_adopt calls it on every collection block before installing it and refuses
with the code negated. The rows:

  V1  every MD-0 tree (C1 maps in three key families, C2 sets, C3 vectors, C4 nested values, C7's values), n = 200 and
      5,000, checked whole: the verifier's verdict is MD-0's own — 0 where the root SHA equals the reference build of
      the same content, a refusal where MD-0 measures it apart (MD-0's open C3 / C6 rows were vec_slice / vec_concat's
      relaxed trie: MD-1 builds the strict trie, and A4's RRB removal leaves a v3 slab no relaxed node)
  V2  every V1 tree cut into its wire images (eve_block_image; a value block its canonical bytes) and adopted children
      first into a fresh kernel, each block under the key its parent's slot names (eve_block_adopt, WIRE.md §7): no
      block refused where V1 answers 0, and the adopted tree checked whole answers V1's verdict
  V3  crafted violations, built here over a fresh kernel's memory: a single-entry child node, an unsorted bucket, a
      stale slot digest, a truncated seal, a nil child under a set bit (the brief's five), and the vector's stale slot,
      hole, truncated seal and a trie root flagged relaxed (a shape a v3 slab cannot hold: CANON_LAYOUT): each answers its own code; a bucket built with a forced hash collision, left sorted,
      answers CANON_KEY_HASH (xxh3_128 has no collision to build a canonical bucket from: the forced one is the only
      way to reach the bucket rules)
  V4  each V3 tree adopted children first: the first refusal carries the tree's code — but the stale slot digest's,
      which is 2: on the wire a slot's digest IS the child's address, so a stale one names a key the child's bytes do
      not hash to (adopt's -2, the truncated seal's code); only in memory, where the slot also carries an address, do
      the two differ — and the vec hole's, -6: the image expansion refuses an empty vec slot before any rule runs
  V5  what a block-by-block adopt cannot see and the whole check (mode 0, vs.net.walk's through program_runtime.vs
      rt-check-canonical) does: a forged count, a misplaced entry — each tree adopted (V4's way, no refusal) and then
      answering its code checked whole (a vec root's shift is a field of the root block, so adopt refuses it: V3 / V4)

usage: kernel_merkle_verify.py [<kernel.wasm>] [--verifier <module.wasm>] [--only V1,V2,...] [--quick]
  <kernel.wasm>  default vs/src/vs/kernel/wasm/kernel.wasm
  --verifier     link a module carrying eve_check_canonical over that kernel (the work's fast path, before the rebuild)
  --quick        n = 200 only
On a kernel with no eve_check_canonical (the work's base: its §1 measurement) the V2 / V4 adopt rows run alone and
count what nothing checks today. Exit 0 iff every row PASS."""
import ctypes, gc, hashlib, importlib.util, os, random, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
_spec = importlib.util.spec_from_file_location("canon", os.path.join(HERE, "kernel_merkle_canon.py"))
canon = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(canon)
kd = canon.kd
import wasmtime as wt
# ExtCID v3: header offsets / widths / flags from A5's v3_layout.py (extcid.vs); body positions by their owners' names
import glob, re
_ls = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(_ls); _ls.loader.exec_module(L)
G = {}
for _f in sorted(glob.glob(os.path.join(VS, "src", "vs", "kernel", "wasm", "*.vs"))):
    for _ln in open(_f, encoding="utf-8"):
        for _n, _v in re.findall(r"\(wasm/global\s+([A-Z][A-Z0-9_]*)\s+(-?\d+|0x[0-9a-fA-F]+)\s*\)", _ln.split(";;", 1)[0]):
            G.setdefault(_n, int(_v, 0))
CORE, SHA_OFF, PAY = L.EXTCID_CORE, L.EXTCID_SHA_OFF, L.EXTCID_OWN + 1
def inner(k, s): return u32(k, s + L.EXTCID_INNER_OFF)
mem, u8, u16, u32, put, le32, sha, pop, xor, sha256, asize = (canon.mem, canon.u8, canon.u16, canon.u32, canon.put,
                                                               canon.le32, canon.sha, canon.pop, canon.xor, canon.sha256,
                                                               canon.asize)
T_MAP, T_BITMAP, T_COLLISION, T_VEC, T_LIST = 0xED, 0x01, 0x03, 0x12, 0x13
Z = bytes(32)

REASONS = {0: "canonical", -1: "no work block", 2: "CANON_SEAL", 7: "CANON_SLOT", 8: "CANON_NIL_CHILD", 9: "CANON_LONE",
           10: "CANON_BUCKET_ORDER", 11: "CANON_LONE_BUCKET", 12: "CANON_KEY_HASH", 13: "CANON_PLACE",
           14: "CANON_COUNT", 15: "CANON_LAYOUT", 16: "CANON_UNRESOLVED"}
ADOPT = {-1: "allocation failed", -2: "the bytes do not hash to the key", -3: "no size class holds it",
         -4: "the SHA table is full", -6: "not a block image the kernel rebuilds"}
M_WHOLE, M_STRICT, M_SHALLOW = 0, 1, 2
def rname(r): return REASONS.get(r, f"code {r}")
def aname(r): return ADOPT.get(r, REASONS.get(-r, f"code {r}")) if r < 0 else f"adopted @{r}"


# ── rows ──────────────────────────────────────────────────────────────────────────────────────────────────────────
ROWS = {"n": 0, "fail": 0}
FAMILY = {}
def row(fam, label, ok, detail=""):
    ROWS["n"] += 1; c = FAMILY.setdefault(fam, [0, 0]); c[0] += 1
    if not ok: ROWS["fail"] += 1; c[1] += 1
    print(("PASS " if ok else "FAIL ") + fam + " " + label + (f"  [{detail}]" if detail else ""), flush=True)
    return ok


# ── the kernel, and the verifier in it or beside it ──────────────────────────────────────────────────────────────
OPT = {"path": None, "verifier": None, "quick": False}
_ENG = {}
def fresh():
    """a fresh kernel (its own memory, its salt), the modules compiled once"""
    if not _ENG:
        _ENG["e"] = kd.mk_engine(); _ENG["k"] = wt.Module.from_file(_ENG["e"], OPT["path"])
        if OPT["verifier"]: _ENG["v"] = wt.Module.from_file(_ENG["e"], OPT["verifier"])
    k = kd.Kern(OPT["path"], engine=_ENG["e"], module=_ENG["k"]); k.set_salt()
    k.vex = None
    if OPT["verifier"]:
        mod = _ENG["v"]
        lk = wt.Linker(k.engine)
        lk.define(k.store, "env", "memory", k.mem)
        for imp in mod.imports:
            if imp.module == "kernel": lk.define(k.store, "kernel", imp.name, k.ex[imp.name])
        k.vex = lk.instantiate(k.store, mod).exports(k.store)
    return k
def has_verifier(k):
    if k.vex is not None: return True
    try: k.ex["eve_check_canonical"]; return True
    except KeyError: return False
def vf(k, name, *a): return (k.vex[name] if k.vex is not None else k.ex[name])(k.store, *a)
def check(k, b, mode=M_STRICT): return vf(k, "eve_check_canonical", b, mode)


# ── the wire: a tree cut into its blocks, children first, each under the key its parent's slot names ──────────────
STR_CID, TIER2, FLAT, TK_CHLF = canon.STR_CID, canon.TIER2, canon.FLAT, canon.TK_CHLF
VEC_ROOT_CID = canon.VEC_ROOT_CID
def headed(k, c):
    return (asize(k, c) >= 288 and inner(k, c) == c and u8(k, c + L.EXTCID_VERSION_OFF) == L.EXTCID_VERSION
            and u8(k, c + L.EXTCID_FLAGS_OFF) & L.EXTCID_F_ACTIVE)
def local_ref(k, v):   # a 64-B kv value the seal images as a slot (eve.vs _ser_is_local_ref: the slot slot_store writes)
    return (u8(k, v + L.EXTCID_VERSION_OFF) == L.EXTCID_VERSION and mem(k, v + L.EXTCID_INNER_OFF + 4, 2) == bytes(2)
            and u8(k, v + L.EXTCID_VERSION_OFF + 1) == 0 and u32(k, v + L.EXTCID_FLAGS_OFF + 4) == 0
            and (u32(k, v + L.EXTCID_FLAGS_OFF) & ~L.EXTCID_F_SEQ_ALL & 0xFFFFFFFF) == L.EXTCID_F_ACTIVE)
def image(k, b):
    n = k.f("eve_block_image", b, 0, 0); assert n > 0, (b, n)
    buf = k.f("alloc_block", k.f("size_to_class", n)); assert buf > 0, (n, buf)
    assert k.f("eve_block_image", b, buf, n) == n
    r = mem(k, buf, n); k.f("free_block_off", buf); return r
def value_canon(k, c):   # a value block's wire form (eve.vs _val_canon_sha's bytes, vs.net.walk value-canon)
    n = u32(k, c + 16)
    if mem(k, c, 16) == STR_CID: return mem(k, c, 20) + bytes(4) + mem(k, c + 24, n)
    tk = u32(k, c)
    return mem(k, c, 4) + bytes(12) + mem(k, c + 16, 4) + (mem(k, c + 20, 4) if tk == TK_CHLF else bytes(4)) + mem(k, c + 24, n)

class Cut:
    """every block a tree reaches, children first, each with the key the slot that names it carries (a deferred slot's
    band is zero: the image the seal folds for it); a scalar rides inline in its parent's band and is no block"""
    def __init__(self, k): self.k, self.order, self.key, self.seen = k, [], {}, set()
    def run(self, root):
        self.key[root] = canon.image_of(self.k, root)
        self.visit(root); return self.order
    def child(self, s):
        k = self.k
        if u8(k, s + L.EXTCID_VERSION_OFF) != L.EXTCID_VERSION or not u8(k, s + L.EXTCID_FLAGS_OFF) & L.EXTCID_F_ACTIVE:
            return None
        c = inner(k, s)
        return c if c >= G["HEADER_SIZE"] else None
    def slots(self, b):
        k = self.k; tag = u8(k, b + L.EXTCID_OWN)
        if tag == T_MAP: return [b + G["ROOT_CHILD_OFF"]]
        if tag == T_LIST:   # a root's head, a node's next and (a node) its value by reference
            return [b + G["LIST_HEAD_OFF"]] + ([] if mem(k, b, 8) == mem(k, canon_list_root(k), 8) else [b + G["LNODE_HEADER_SIZE"]])
        if tag == T_VEC:
            if mem(k, b, 16) == VEC_ROOT_CID: return [b + G["VEC_TAIL_OFF"], b + G["VEC_TRIE_OFF"]]
            return [b + G["VEC_NODE_CHILDREN_OFF"] + CORE * i for i in range(k.f("vec_node_occupied", b))]
        if tag == T_BITMAP:
            cc, dc = pop(u32(k, b + G["NODE_NODE_BM_OFF"])), pop(u32(k, b + G["NODE_DATA_BM_OFF"]))
            c0 = b + G["NODE_CHILDREN_OFF"]
            return [c0 + CORE * i for i in range(cc)] + self.kvs(c0 + CORE * cc + 16 * dc, dc, cc)
        if tag == T_COLLISION:
            return self.kvs(b + G["HAMTK_COLL_ENTRIES_OFF"], u8(k, b + G["HAMTK_COLL_COUNT_OFF"]), 0)
        return []
    def kvs(self, p, n, idx0):
        k, out = self.k, []
        for j in range(n):
            kl = u32(k, p); v = p + 8 + kl; vl = u32(k, v - 4)
            if vl == CORE and idx0 + j < 32 and local_ref(k, v): out.append(v)
            p = v + vl
        return out
    def visit(self, c):
        if c in self.seen: return
        self.seen.add(c); k = self.k
        if headed(k, c):
            for s in self.slots(c):
                ch = self.child(s)
                if ch is None: continue
                band = mem(k, s + SHA_OFF, L.EXTCID_SHA_SIZE)
                self.key.setdefault(ch, band if band != Z else canon.image_of(k, ch))
                self.visit(ch)
            self.order.append(("coll", c))
        elif mem(k, c, 16) == STR_CID or u32(k, c) in FLAT:
            self.order.append(("value", c))

_LROOT = {}
def canon_list_root(k):   # a list root block of this kernel (its CID tells a list root from a node)
    if id(k) not in _LROOT: _LROOT[id(k)] = k.f("list_create")
    return _LROOT[id(k)]

def stage(k, data):
    b = k.f("alloc_block", k.f("size_to_class", max(len(data), 1))); assert b > 0, (len(data), b)
    put(k, b, data); return b
def adopt_one(tk, img, key):
    s, kb = stage(tk, img), stage(tk, key)
    r = tk.f("eve_block_adopt", s, len(img), kb)
    tk.f("free_block_off", s); tk.f("free_block_off", kb)
    if r > 0 and tk.vex is not None and headed(tk, r):
        # the fast path (--verifier over a kernel whose adopt row has no check yet): the row's shallow check, run on
        # the block it just installed — the same check, after the install where the kernel's runs before it
        c = check(tk, r, M_SHALLOW)
        if c: return -c
    return r
def adopt_tree(k, root, tk):
    """root's tree adopted into tk children first: (the root's offset there or the first refusal, the block refused,
    its kind, blocks adopted)"""
    cut = Cut(k); order = cut.run(root); n = 0
    for kind, c in order:
        r = adopt_one(tk, image(k, c) if kind == "coll" else value_canon(k, c), cut.key[c])
        if r < 0: return r, c, kind, n
        n += 1; last = r
    return last, None, None, n


# ── V1 / V2: MD-0's trees ─────────────────────────────────────────────────────────────────────────────────────────
STATS = {"trees": 0, "blocks": 0, "refused": 0}
def v1v2(fam, label, k, tree, md0_canon, tk):
    """the verdict, then the round trip; md0_canon: MD-0's own criterion for this tree"""
    tag = u8(k, tree + 256); whole = "hm_check_canonical" if tag == T_MAP else "vec_check_canonical"
    STATS["trees"] += 1
    v = None
    if has_verifier(k):
        v = vf(k, whole, tree)
        want = "0" if md0_canon else "a refusal (MD-0 measures it apart)"
        row("V1", f"{fam} {label}: {whole} answers {want}", (v == 0) == md0_canon, rname(v))
    r, bad, kind, n = adopt_tree(k, tree, tk)
    STATS["blocks"] += n
    if r < 0: STATS["refused"] += 1
    if md0_canon:
        row("V2", f"{fam} {label}: {n} blocks adopted children first, none refused", r > 0,
            "" if r > 0 else f"{kind} @{bad}: {aname(r)}")
    elif r > 0:
        row("V2", f"{fam} {label}: adopted ({n} blocks) — a tree MD-0 measures apart", v is None or v == 0,
            "" if v is None else f"the verifier answers {rname(v)} whole, and adopt took every block: each was fine alone")
    else:
        row("V2", f"{fam} {label}: adopt refuses it ({kind} @{bad}: {aname(r)}), as V1 does whole",
            v is not None and v != 0, f"V1 {rname(v) if v is not None else '-'}")
    if r > 0 and v is not None:
        a = vf(tk, whole, r)
        row("V2", f"{fam} {label}: the adopted tree checked whole answers V1's {rname(v)}", a == v, rname(a))


def sizes(): return (200,) if OPT["quick"] else (200, 5000)

def c1():
    F = canon.FAMS
    for n in sizes():
        for fam in F.values():
            k, tk = fresh(), fresh(); tag = f"map {fam.name} n={n}"
            ks = list(range(n)); ref = canon.build(k, fam, ks); R = sha(k, ref)
            rnd = ks[:]; random.Random(1).shuffle(rnd)
            def detour():
                m = canon.build(k, fam, range(2 * n))
                for i in range(n, 2 * n): m = canon.dissoc(k, m, fam.key(k, i))
                return m
            def vdetour():
                m = ref
                for i in range(0, n, 7):
                    m = canon.assoc(k, canon.assoc(k, m, fam.key(k, i), fam.alt(k, i)), fam.key(k, i), fam.val(k, i))
                return m
            def half():
                m = ref
                for i in range(0, n, 2): m = canon.dissoc(k, m, fam.key(k, i))
                for i in range(0, n, 2): m = canon.assoc(k, m, fam.key(k, i), fam.val(k, i))
                return m
            def rebuild():
                m = ref
                for i in ks: m = canon.dissoc(k, m, fam.key(k, i))
                for i in ks: m = canon.assoc(k, m, fam.key(k, i), fam.val(k, i))
                return m
            def deferred():
                k.f("eve_defer_seal_set", 1)
                try: return canon.build(k, fam, ks)
                finally: k.f("eve_defer_seal_set", 0)
            v1v2(tag, "S01 insert ascending", k, ref, True, tk)
            for label, f in [("S02 insert descending", lambda: canon.build(k, fam, reversed(ks))),
                             ("S03 insert shuffled", lambda: canon.build(k, fam, rnd)),
                             ("S06 transient", lambda: canon.transient_build(k, fam, ks)),
                             ("S08 value detour", vdetour),
                             ("S09 single-key churn", lambda: canon.assoc(k, canon.dissoc(k, ref, fam.key(k, 7)), fam.key(k, 7), fam.val(k, 7))),
                             ("S10 dissoc detour", detour), ("S11 dissoc half, re-assoc", half),
                             ("S12 dissoc everything, rebuild", rebuild), ("S15 eve_defer_seal_set 1", deferred)]:
                m = f(); v1v2(tag, label, k, m, sha(k, m) == R, tk)
            for label, m in [("control: one value differs", canon.assoc(k, ref, fam.key(k, n // 2), fam.alt(k, n // 2))),
                             ("control: one key absent", canon.dissoc(k, ref, fam.key(k, n // 3)))]:
                v1v2(tag, label, k, m, True, tk)
            del k, tk; gc.collect()
    k, tk = fresh(), fresh()
    for label, (kb, vb) in [("{\":a\" 1}", (canon.leaf_key(k, "\x03:a"), k.box(1))), ("{:a 1}", (canon.leaf_key(k, ":a"), k.box(1))),
                            ("{\"k\" \":v\"}", (canon.leaf_key(k, "k"), canon.string(k, ":v"))),
                            ("{\"k\" :v}", (canon.leaf_key(k, "k"), canon.keyword(k, ":v")))]:
        v1v2("map domain", label, k, canon.assoc(k, k.f("hm_create"), kb, vb), True, tk)
    v1v2("map domain", "{} (empty)", k, k.f("hm_create"), True, tk)

def c2():
    for n in sizes():
        k, tk = fresh(), fresh(); ks = list(range(n)); tag = f"set n={n}"
        ref = canon.setof(k, ks); R = sha(k, ref)
        rnd = ks[:]; random.Random(2).shuffle(rnd)
        def detour():
            m = canon.setof(k, range(2 * n))
            for i in range(n, 2 * n): m = canon.dissoc(k, m, canon.num_key(k, i))
            k.f("hm_set_flag", m, 1); return m
        def transient():
            t = k.f("hm_transient", k.f("hm_create"))
            for i in ks: t = k.f("hm_assoc_mut_off", t, canon.num_key(k, i), k.box(i), 7)
            m = k.f("hm_persistent", t, 7); k.f("hm_set_flag", m, 1); return m
        v1v2(tag, "ascending", k, ref, True, tk)
        for label, f in [("descending", lambda: canon.setof(k, reversed(ks))), ("shuffled", lambda: canon.setof(k, rnd)),
                         ("transient", transient), ("disj detour", detour)]:
            m = f(); v1v2(tag, label, k, m, sha(k, m) == R, tk)
        for label, m in [("control: one member differs", canon.setof(k, [n + 7 if i == n // 2 else i for i in ks])),
                         ("control: one member absent", canon.setof(k, [i for i in ks if i != n // 3]))]:
            v1v2(tag, label, k, m, True, tk)
        mp = k.f("hm_create")
        for i in ks: mp = canon.assoc(k, mp, canon.num_key(k, i), k.box(i))
        v1v2(tag, "the map with the set's entries", k, mp, True, tk)
        v1v2(tag, "a vector [set map]", k, k.f("vec_conj_off", k.f("vec_conj_off", k.f("vec_create"), ref), mp), True, tk)
        v1v2(tag, "{0 set}", k, canon.assoc(k, k.f("hm_create"), canon.num_key(k, 0), ref), True, tk)
        v1v2(tag, "{0 map}", k, canon.assoc(k, k.f("hm_create"), canon.num_key(k, 0), mp), True, tk)
        del k, tk; gc.collect()

def c3():
    for n in sizes():
        k, tk = fresh(), fresh(); xs = list(range(n)); tag = f"vector n={n}"
        ref = canon.vconj(k, xs); R = sha(k, ref)
        def lin():
            v = k.f("vec_create")
            for x in xs: v = k.f("vec_conj_lin", v, k.box(x))
            return v
        def popd():
            v = canon.vconj(k, range(n + 100))
            for _ in range(100): v = k.f("vec_pop", v)
            return v
        def assocd():
            v = ref
            for i in range(0, n, 7): v = canon.vassoc(k, canon.vassoc(k, v, i, k.box(-1)), i, k.box(i))
            return v
        def deferred():
            k.f("eve_defer_seal_set", 1)
            try: return canon.vconj(k, xs)
            finally: k.f("eve_defer_seal_set", 0)
        v1v2(tag, "vec_conj_off", k, ref, True, tk)
        for label, f in [("vec_transient / vec_push_mut_spill / vec_persistent", lambda: canon.vtransient(k, xs)),
                         ("vec_conj_lin", lin), ("pop detour", popd), ("assoc detour", assocd),
                         ("vec_slice [50, 50+n) of n+100", lambda: k.f("vec_slice", canon.vconj(k, range(-50, n + 50)), 50, 50 + n)),
                         ("vec_concat of [0, n/2) and [n/2, n)", lambda: k.f("vec_concat", canon.vconj(k, range(n // 2)), canon.vconj(k, range(n // 2, n)))),
                         ("eve_defer_seal_set 1", deferred)]:
            v = f(); v1v2(tag, label, k, v, k.f("vec_count", v) == n and sha(k, v) == R, tk)
        for label, v in [("control: one element differs", canon.vassoc(k, ref, n // 2, k.box(-5))),
                         ("control: one shorter", k.f("vec_pop", ref))]:
            v1v2(tag, label, k, v, True, tk)
        for m in (0, 1, 31, 32, 33, 64, 65, 1024, 1056, 1057):   # the shape's edges: tail-only, one trie leaf, each shift
            v1v2("vector edges", f"vec_conj_off of {m}", k, canon.vconj(k, range(m)), True, tk)
        del k, tk; gc.collect()

def c4():
    k, tk = fresh(), fresh(); n = 200; I = canon.FAMS["int32"]
    def inner_map(i, order): return canon.build(k, I, order, val=lambda k, j: k.box(i + j))
    def outer(order, val):
        m = k.f("hm_create")
        for i in order: m = canon.assoc(k, m, k.box(i), val(i))
        return m
    cases = [("a map of maps", lambda: outer(range(n), lambda i: inner_map(i, [0, 1])),
              lambda: outer(reversed(range(n)), lambda i: inner_map(i, [1, 0]))),
             ("a map of vectors", lambda: outer(range(n), lambda i: canon.vconj(k, [i, i + 1])),
              lambda: outer(reversed(range(n)), lambda i: canon.vtransient(k, [i, i + 1]))),
             ("a vector of maps", lambda: canon.vconj_blocks(k, [inner_map(i, [0, 1]) for i in range(n)]),
              lambda: canon.vconj_blocks(k, [inner_map(i, [1, 0]) for i in range(n)])),
             ("a map of maps of vectors", lambda: outer(range(n), lambda i: canon.assoc(k, k.f("hm_create"), k.box(0), canon.vconj(k, [i]))),
              lambda: outer(reversed(range(n)), lambda i: canon.assoc(k, k.f("hm_create"), k.box(0), canon.vtransient(k, [i]))))]
    for label, fa, fb in cases:
        a, b = fa(), fb()
        v1v2("nested", label + " (first order)", k, a, True, tk)
        v1v2("nested", label + " (second order)", k, b, sha(k, a) == sha(k, b), tk)
    v1v2("nested", "control: one inner value differs", k, outer(range(n), lambda i: inner_map(i if i != 77 else -77, [0, 1])), True, tk)

def c7():
    k, tk = fresh(), fresh()
    for c in canon.CASES:
        e = canon.edn(c); name = e if len(e) <= 48 else e[:45] + "..."
        v1v2("codec", name, k, canon.kval(k, c), True, tk)


# ── V3 / V4 / V5: crafted trees ───────────────────────────────────────────────────────────────────────────────────
def slice_of(h, s): return (int.from_bytes(h, "little") >> s) & 31
def kh(k, data):        # xxh3_128 of bytes, the kernel's
    s, o = stage(k, data), stage(k, bytes(16)); k.f("xxh3_128", s, len(data), o)
    r = mem(k, o, 16); k.f("free_block_off", s); k.f("free_block_off", o); return r
def ref_slot(k, child):  # a 64-B reference as every writer stages it: slot_store writes the whole slot
    s = k.f("alloc_block", 4); assert s > 0
    k.f("slot_store", s, child)
    return s
def node_pay(k, n):     # hamt.vs node_payload_size: the header, the children, the key hashes, the kv entries
    return (G["NODE_HEADER_PAYLOAD"] + CORE * pop(u32(k, n + G["NODE_NODE_BM_OFF"])) + 16 * pop(u32(k, n + G["NODE_DATA_BM_OFF"]))
            + u16(k, n + G["NODE_KVTOTAL_OFF"]))
def root_node(k, m): return inner(k, m + G["ROOT_CHILD_OFF"])
def reseal_up(k, chain):
    """chain = [map root, its node, …, the node changed]: each parent's slot naming the next carries its image again
    and each parent is sealed again over it, bottom-up (what a writer does on the path it rebuilds)"""
    for parent, child in reversed(list(zip(chain, chain[1:]))):
        tag = u8(k, parent + L.EXTCID_OWN)
        if tag == T_MAP: s, pay = parent + G["ROOT_CHILD_OFF"], G["ROOT_PAYLOAD_SIZE"]
        elif tag == T_VEC and mem(k, parent, 16) == VEC_ROOT_CID: s, pay = parent + G["VEC_TRIE_OFF"], G["VEC_ROOT_PAYLOAD"]
        elif tag == T_VEC:
            c0 = parent + G["VEC_NODE_CHILDREN_OFF"]
            s = next(c0 + CORE * i for i in range(32) if inner(k, c0 + CORE * i) == child); pay = G["VEC_NODE_PAYLOAD"]
        else:
            c0 = parent + G["NODE_CHILDREN_OFF"]; cc = pop(u32(k, parent + G["NODE_NODE_BM_OFF"]))
            s = next(c0 + CORE * i for i in range(cc) if inner(k, c0 + CORE * i) == child)
            pay = node_pay(k, parent)
        k.f("slot_store", s, child); k.f("seal_block", parent, pay)
def int_map(k, n): return canon.build(k, canon.FAMS["int32"], range(n))

def crafted():
    """(label, k, tree, code it must answer, adopt code) — each over its own fresh kernel"""
    out = []
    # 1. a single-entry child node: {a b} with a and b in two slots of the root node, b moved into a node of its own
    k = fresh(); a, b = None, None
    for i in range(1, 200):
        if slice_of(kh(k, le32(0)), 0) != slice_of(kh(k, le32(i)), 0): a, b = 0, i; break
    m0 = int_map(k, 0); m0 = canon.assoc(k, canon.assoc(k, m0, k.box(a), k.box(100)), k.box(b), k.box(101))
    rn0 = root_node(k, m0)
    assert pop(u32(k, rn0 + G["NODE_DATA_BM_OFF"])) == 2 and pop(u32(k, rn0 + G["NODE_NODE_BM_OFF"])) == 0
    c0 = rn0 + G["NODE_CHILDREN_OFF"]
    hashes = [mem(k, c0 + 16 * i, 16) for i in range(2)]
    p = c0 + 32; ents = []
    for _ in range(2):
        kl = u32(k, p); vl = u32(k, p + 4 + kl); ents.append(mem(k, p, 8 + kl + vl)); p += 8 + kl + vl
    ib = [i for i in range(2) if mem(k, c0 + 16 * i, 16) == kh(k, le32(b))][0]; ia = 1 - ib
    hb, eb, ha, ea = hashes[ib], ents[ib], hashes[ia], ents[ia]
    lone = k.f("alloc_bitmap_node", 1 << slice_of(hb, 5), 0, 0, stage(k, hb), stage(k, eb), len(eb))
    rn = k.f("alloc_bitmap_node", 1 << slice_of(ha, 0), 1 << slice_of(hb, 0), ref_slot(k, lone), stage(k, ha), stage(k, ea), len(ea))
    m = k.f("hm_create"); k.st(m + G["ROOT_COUNT_OFF"], 2); put(k, m + G["ROOT_CHILD_OFF"], mem(k, ref_slot(k, rn), CORE))
    k.f("seal_block", m, G["ROOT_PAYLOAD_SIZE"])
    out.append(("map: a single-entry child node (KR's lone survivor left below the root node)", k, m, 9, 9))
    # 2. an unsorted bucket: two keys forced to one hash (raw hm_assoc), then their order swapped
    def bucket_map(k):
        h = kh(k, le32(5)); fl = k.f("alloc_block", 3)
        m = k.f("hm_create")
        for key in (5, 6):
            m = k.f("hm_assoc", m, stage(k, h), stage(k, le32(key)), 4, ref_slot(k, k.box(key)), CORE, fl)
        rn = root_node(k, m); bk = inner(k, rn + G["NODE_CHILDREN_OFF"])
        assert u8(k, bk + L.EXTCID_OWN) == T_COLLISION and u8(k, bk + G["HAMTK_COLL_COUNT_OFF"]) == 2
        return m, rn, bk
    k = fresh(); m, rn, bk = bucket_map(k)
    ce = bk + G["HAMTK_COLL_ENTRIES_OFF"]; p = ce; e = []
    for _ in range(2):
        kl = u32(k, p); vl = u32(k, p + 4 + kl); e.append(mem(k, p, 8 + kl + vl)); p += 8 + kl + vl
    put(k, ce, e[1] + e[0]); k.f("seal_block", bk, G["HAMTK_COLL_ENTRIES_OFF"] - PAY + len(e[0]) + len(e[1]))
    reseal_up(k, [m, rn, bk])
    out.append(("map: an unsorted bucket (its two keys swapped)", k, m, 10, 10))
    k = fresh(); m, _, _ = bucket_map(k)
    out.append(("map: a sorted bucket of a forced collision (control: the forced hash refused)", k, m, 12, 12))
    # 3. a stale slot digest: a root-node slot's band changed, the node and the root sealed again over it
    k = fresh(); m = int_map(k, 200); rn = root_node(k, m)
    sb = rn + G["NODE_CHILDREN_OFF"] + SHA_OFF
    put(k, sb, bytes([u8(k, sb) ^ 1])); k.f("seal_block", rn, node_pay(k, rn)); reseal_up(k, [m, rn])
    out.append(("map: a stale slot digest (a root-node child's band)", k, m, 7, 2))
    # 4. a truncated seal: a child node sealed 16 bytes short (H1), its parents sealed again over that digest
    k = fresh(); m = int_map(k, 200); rn = root_node(k, m); c = inner(k, rn + G["NODE_CHILDREN_OFF"])
    k.f("seal_block", c, node_pay(k, c) - 16); reseal_up(k, [m, rn, c])
    out.append(("map: a truncated seal (a child node's, 16 B short)", k, m, 2, 2))
    # 5. a nil child under a set bit: a root-node child slot emptied, its node bit kept
    k = fresh(); m = int_map(k, 200); rn = root_node(k, m)
    put(k, rn + G["NODE_CHILDREN_OFF"], bytes(CORE)); k.f("seal_block", rn, node_pay(k, rn)); reseal_up(k, [m, rn])
    out.append(("map: a nil child under a set node bit", k, m, 8, 8))
    # the vector's: the trie root's slot 0 band changed · its slot 2 emptied (a hole) · a leaf sealed short
    def vec200(k):
        v = canon.vconj(k, range(200)); t = inner(k, v + G["VEC_TRIE_OFF"]); return v, t
    NP, C0 = G["VEC_NODE_PAYLOAD"], G["VEC_NODE_CHILDREN_OFF"]
    k = fresh(); v, t = vec200(k)
    put(k, t + C0 + SHA_OFF, bytes([u8(k, t + C0 + SHA_OFF) ^ 1])); k.f("seal_block", t, NP); reseal_up(k, [v, t])
    out.append(("vector: a stale slot digest (a trie child's band)", k, v, 7, 2))
    k = fresh(); v, t = vec200(k)
    put(k, t + C0 + 2 * CORE, bytes(CORE)); k.f("seal_block", t, NP); reseal_up(k, [v, t])
    out.append(("vector: a hole (an emptied slot below the last)", k, v, 8, -6))
    k = fresh(); v, t = vec200(k); lf = inner(k, t + C0)
    k.f("seal_block", lf, C0 - PAY + CORE * 31); reseal_up(k, [v, t, lf])   # its last slot's image left out of the seal
    out.append(("vector: a truncated seal (a leaf's, one slot short)", k, v, 2, 2))
    k = fresh(); v = canon.vconj(k, range(200)); k.st(v + G["VEC_SHIFT_OFF"], 10); k.f("seal_block", v, G["VEC_ROOT_PAYLOAD"])
    out.append(("vector: a shift past the least (10 for 192 trie elements; a field of the root itself)", k, v, 15, 15))
    # a trie root flagged relaxed: no producer leaves one (MD-1's canonical re-pack; A4's RRB removal, A0 9:18 PM ET, leaves
    # CANON_RELAXED no producer, its global deleted by A3), so it is crafted here — the node's flag byte (@257) set, the node and
    # the root sealed again over it, as an older kernel's slice left it flagged. A v3 slab cannot hold that shape: verify
    # answers CANON_LAYOUT and adopt refuses it with CANON_LAYOUT (A0 ruling 10:48 PM ET). The rule is unchanged: a
    # non-canonical vector is refused by both.
    k = fresh(); v, t = vec200(k)
    k.st(t + G["VEC_NODE_FLAGS_OFF"], u8(k, t + G["VEC_NODE_FLAGS_OFF"]) | 1); k.f("seal_block", t, NP); reseal_up(k, [v, t])
    out.append(("vector: a trie root flagged relaxed (a shape a v3 slab cannot hold)", k, v, 15, 15))
    return out

def crafted_whole():
    """trees each block of which adopts, wrong only whole (V5)"""
    out = []
    k = fresh(); m = int_map(k, 200); k.st(m + G["ROOT_COUNT_OFF"], 199); k.f("seal_block", m, G["ROOT_PAYLOAD_SIZE"])
    out.append(("map: a forged count (200 entries, the root says 199)", k, m, 14))
    k = fresh(); m = int_map(k, 10); rn = root_node(k, m)
    cc, dc = pop(u32(k, rn + G["NODE_NODE_BM_OFF"])), pop(u32(k, rn + G["NODE_DATA_BM_OFF"])); assert dc >= 2, dc
    hb = rn + G["NODE_CHILDREN_OFF"] + CORE * cc; kv = hb + 16 * dc
    def ent(p): kl = u32(k, p); return 8 + kl + u32(k, p + 4 + kl)
    n0 = ent(kv); n1 = ent(kv + n0)
    h0, h1 = mem(k, hb, 16), mem(k, hb + 16, 16); e0 = mem(k, kv, n0); e1 = mem(k, kv + n0, n1)
    put(k, hb, h1 + h0); put(k, kv, e1 + e0); k.f("seal_block", rn, node_pay(k, rn)); reseal_up(k, [m, rn])
    out.append(("map: two inline entries swapped (each at the other's bit)", k, m, 13))
    return out

def v345(only):
    for label, k, tree, code, acode in crafted():
        if has_verifier(k) and (not only or "V3" in only):
            got = check(k, tree)
            row("V3", f"{label}: answers {rname(code)}", got == code, rname(got))
        if not only or "V4" in only:
            tk = fresh(); r, bad, kind, n = adopt_tree(k, tree, tk)
            note = (" (on the wire a stale digest is a key the child's bytes do not hash to)" if code == 7 and acode == 2
                    else " (the image expansion refuses a vec node's empty slot before any rule)" if acode == -6 else "")
            want = -acode if acode > 0 else acode
            row("V4", f"{label}: adopt refuses it, {aname(want)}{note}", r == want,
                f"{aname(r)} at {kind} @{bad} after {n} blocks" if r < 0 else f"every block adopted ({n})")
            del tk
        del k; gc.collect()
    if only and "V5" not in only: return
    for label, k, tree, code in crafted_whole():
        tk = fresh(); r, bad, kind, n = adopt_tree(k, tree, tk)
        if not has_verifier(k):
            row("V5", f"{label}: adopted block by block ({n} blocks)", r > 0, aname(r)); continue
        row("V5", f"{label}: every block adopts alone", r > 0, f"{aname(r)} at {kind} @{bad}" if r < 0 else "")
        if r > 0:
            got = check(tk, r, M_WHOLE)
            row("V5", f"{label}: checked whole there (mode 0, vs.net.walk's) answers {rname(code)}", got == code, rname(got))
        got = check(k, tree)
        row("V5", f"{label}: hm/vec_check_canonical answers {rname(code)} in the slab that built it", got == code, rname(got))
        del k, tk; gc.collect()


def main():
    args = sys.argv[1:]
    OPT["path"] = args[0] if args and not args[0].startswith("--") else os.path.join(VS, "src", "vs", "kernel", "wasm", "kernel.wasm")
    if "--verifier" in args: OPT["verifier"] = os.path.abspath(args[args.index("--verifier") + 1])
    OPT["quick"] = "--quick" in args
    only = set(args[args.index("--only") + 1].split(",")) if "--only" in args else None
    k = fresh(); have = has_verifier(k); del k
    print(f"INFO kernel {OPT['path']} ({hashlib.sha256(open(OPT['path'], 'rb').read()).hexdigest()[:12]})"
          + (f", verifier {OPT['verifier']}" if OPT["verifier"] else "")
          + ("" if have else " — no eve_check_canonical: the adopt rows alone (the base's §1)"), flush=True)
    t0 = time.perf_counter()
    if not only or only & {"V1", "V2"}:
        for name, f in [("C1", c1), ("C2", c2), ("C3", c3), ("C4", c4), ("C7", c7)]:
            t = time.perf_counter(); f(); print(f"INFO {name}'s trees done in {time.perf_counter() - t:.1f} s", flush=True)
        print(f"INFO V2: {STATS['trees']} trees cut and adopted, {STATS['blocks']} blocks adopted, {STATS['refused']} trees refused")
    if not only or only & {"V3", "V4", "V5"}:
        t = time.perf_counter(); v345(only); print(f"INFO crafted trees done in {time.perf_counter() - t:.1f} s", flush=True)
    dt = time.perf_counter() - t0
    fams = ", ".join(f"{f} {c[0] - c[1]}/{c[0]}" for f, c in sorted(FAMILY.items()))
    print(f"KERNEL-MERKLE-VERIFY: {'PASS' if ROWS['fail'] == 0 else 'FAIL'} {ROWS['n'] - ROWS['fail']}/{ROWS['n']} rows "
          f"({fams}); {dt:.1f} s")
    sys.exit(0 if ROWS["fail"] == 0 else 1)


if __name__ == "__main__":
    main()
