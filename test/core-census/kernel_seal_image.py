#!/usr/bin/env python3
"""D-OPT-1, the narrowed seal image, at ExtCID v3 (tooling, not product code): python `wasmtime` over kernel.wasm alone,
the harness of vs/test-xfail/retirement-epochs/kernel_direct.py (as kernel_merkle_canon.py beside it); every ExtCID width,
offset and flag from A5's vs/test/core-census/v3_layout.py (extcid.vs), every body position its owner's global read from
the kernel sources by name. The v3 digest is
docs/extcid-v3-format.md §2.6.

The seal hashes a block's IMAGE (eve.vs THE SEAL IMAGE): [tag][payload] with every inner 64-B slot replaced by its 32-B
SHA field (a deferred slot's computed from its child) — its head 0..31 left out. The rows:

  I  the image as implemented: for every reachable block of every sample tree, the kernel's wire image (eve_block_image)
     equals the image this file builds from the block's bytes by the definition above, byte for byte; sha256 of it is
     the block's SHA; and its length is the payload's less EXTCID_CORE − EXTCID_SHA_SIZE (32) bytes a slot. The totals
     (image bytes vs the 1 + payload the seal hashed) are printed.
  P  world-independence (ExtCID v3 has one seal — v2's aegis_seal_mode 1 pass is gone): each tree built again by the same
     steps in a fresh kernel — every block pairwise: SHA equal, image equal; the defer flag (eve_defer_seal_set 1) seals
     alike; a child whose own extension carries a SPEC_ID (HAS_SPEC_ID, not ATTESTED) seals its parent alike — the slot
     copies the core alone; vec_create's constant empty-root digest is the seal of its image.
  A  write -> seal -> image -> adopt -> read: every block of a tree cut (eve_block_image) and adopted into a FRESH kernel
     on its own memory (eve_block_adopt, keyed as a parent's slot names it: a set root's SHA XOR 0xEE...), the values read
     back through the adopted root (hm_get_off / vec_nth_off / counts) equal the ones written, every adopted block's SHA
     and re-cut image equal the source's; refusals: a vec-node image whose slot run is 32 zero bytes (an empty slot) -6,
     a short map-root image -6, a wrong key -2.
  F  (with --fixtures <vsv2-blocks.edn>) the fixture corpus the kernel's own program cut (vs/scripts/gen-net-fixtures):
     each row's blocks adopted into a fresh kernel under their keys, every one accepted, every collection block re-cut
     (eve_block_image) to the fixture's image byte for byte. The fixture is a golden (A0 re-mints it once after the v3
     build, R-A0.7): until then it holds v2 images, which a v3 kernel refuses.

usage: kernel_seal_image.py <kernel.wasm> [--only I,P,A,F] [--fixtures <edn>]   exit 0 iff every row PASS"""
import ctypes, gc, glob, hashlib, importlib.util, os, re, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
spec = importlib.util.spec_from_file_location("kd", os.path.join(VS, "test", "xfail", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)
_ls = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(_ls); _ls.loader.exec_module(L)
G = {}
for _f in sorted(glob.glob(os.path.join(VS, "src", "vs", "kernel", "wasm", "*.vs"))):
    for _ln in open(_f, encoding="utf-8"):
        for _n, _v in re.findall(r"\(wasm/global\s+([A-Z][A-Z0-9_]*)\s+(-?\d+|0x[0-9a-fA-F]+)\s*\)", _ln.split(";;", 1)[0]):
            G.setdefault(_n, int(_v, 0))

T_MAP, T_BITMAP, T_COLLISION, T_VEC, T_LIST = G["T_MAP"], G["T_HAMT_NODE_BITMAP"], G["T_HAMT_NODE_COLLISION"], G["T_VEC"], G["T_LIST"]
MAP_ROOT_CID = bytes([0x99] * 8 + [0xCC] * 8)
VEC_ROOT_CID = bytes([0x55] * 8 + [0x66] * 8)
EE = bytes([0xEE] * 32)
CORE, SHA_OFF, SHA_SIZE, TAG = L.EXTCID_CORE, L.EXTCID_SHA_OFF, L.EXTCID_SHA_SIZE, L.EXTCID_OWN
GROW = CORE - SHA_SIZE                 # the bytes a slot holds past its image


def mem(k, off, n): return ctypes.string_at(k.base() + off, n)
def u8(k, off): return mem(k, off, 1)[0]
def u16(k, off): return int.from_bytes(mem(k, off, 2), "little")
def u32(k, off): return int.from_bytes(mem(k, off, 4), "little")
def put(k, off, data): ctypes.memmove(k.base() + off, data, len(data))
def sha(k, b): return mem(k, b + SHA_OFF, SHA_SIZE)
def pop(x): return bin(x & 0xFFFFFFFF).count("1")
def xor(a, b): return bytes(p ^ q for p, q in zip(a, b))
def sha256(b): return hashlib.sha256(b).digest()
def asize(k, off): return u32(k, G["HEADER_SIZE"] + (off - G["HEADER_SIZE"]) // G["REGION_SIZE"] * G["REGION_SIZE"] + G["PHV2_BLOCK_SIZE"])
def inner(k, s): return u32(k, s + L.EXTCID_INNER_OFF)


ROWS = {"n": 0, "fail": 0}
FAMILY = {}
def row(fam, label, ok, detail=""):
    ROWS["n"] += 1; c = FAMILY.setdefault(fam, [0, 0]); c[0] += 1
    if not ok: ROWS["fail"] += 1; c[1] += 1
    print(("PASS " if ok else "FAIL ") + fam + " " + label + (f"  [{detail}]" if detail else ""), flush=True)
    return ok


# ── the block layouts (eve.vs _blk_payload / _ser_walk's dispatch), every position its owner's global ───────────────
def headed(k, c):
    return (c >= G["HEADER_SIZE"] and asize(k, c) >= 288 and inner(k, c) == c
            and u8(k, c + L.EXTCID_VERSION_OFF) == L.EXTCID_VERSION and u8(k, c + L.EXTCID_FLAGS_OFF) & L.EXTCID_F_ACTIVE)

def local_ref(k, v):   # eve.vs _ser_is_local_ref: the slot slot_store writes (the CID's page check aside)
    f = u32(k, v + L.EXTCID_FLAGS_OFF)
    return (mem(k, v + L.EXTCID_INNER_OFF + 4, 2) == bytes(2) and u8(k, v + L.EXTCID_VERSION_OFF) == L.EXTCID_VERSION
            and u8(k, v + L.EXTCID_VERSION_OFF + 1) == 0 and u32(k, v + L.EXTCID_FLAGS_OFF + 4) == 0
            and (f & ~L.EXTCID_F_SEQ_ALL & 0xFFFFFFFF) == L.EXTCID_F_ACTIVE)

def layout(k, b):
    """[(kind, offset, length)] over b's sealed range [b+TAG, b+TAG+1+payload): 'raw' content and 'slot' 64-B slots"""
    tag = u8(k, b + TAG); out = []
    def raw(a, z):
        if z > a: out.append(("raw", a, z - a))
    if tag == T_MAP:
        h = b + G["ROOT_CHILD_OFF"]; raw(b + TAG, h); out.append(("slot", h, CORE))
        end = b + TAG + 1 + G["ROOT_PAYLOAD_SIZE"]; raw(h + CORE, end); return out, end
    if tag == T_LIST:
        h = b + G["LIST_HEAD_OFF"]; raw(b + TAG, h); out.append(("slot", h, CORE))
        if is_list_root(k, b):
            end = b + TAG + 1 + G["LIST_ROOT_PAYLOAD"]; raw(h + CORE, end); return out, end
        v = b + G["LNODE_HEADER_SIZE"]; raw(h + CORE, v); out.append(("slot", v, CORE))   # the value, by reference
        return out, v + CORE
    if tag == T_VEC:
        if mem(k, b, 16) == VEC_ROOT_CID:
            raw(b + TAG, b + G["VEC_TAIL_OFF"]); out += [("slot", b + G["VEC_TAIL_OFF"], CORE), ("slot", b + G["VEC_TRIE_OFF"], CORE)]
            end = b + TAG + 1 + G["VEC_ROOT_PAYLOAD"]; raw(b + G["VEC_TRIE_OFF"] + CORE, end); return out, end
        c0 = b + G["VEC_NODE_CHILDREN_OFF"]
        a = asize(k, b); cap = 32 if a < G["VEC_NODE_CHILDREN_OFF"] + CORE else min(32, (a - G["VEC_NODE_CHILDREN_OFF"]) // CORE)
        occ = cap
        while occ and u8(k, c0 + (occ - 1) * CORE + L.EXTCID_VERSION_OFF) == 0: occ -= 1
        raw(b + TAG, c0); out += [("slot", c0 + i * CORE, CORE) for i in range(occ)]
        return out, c0 + occ * CORE
    if tag == T_BITMAP:
        dbm, nbm, kvt = u32(k, b + G["NODE_DATA_BM_OFF"]), u32(k, b + G["NODE_NODE_BM_OFF"]), u16(k, b + G["NODE_KVTOTAL_OFF"])
        cc, dc = pop(nbm), pop(dbm); c0 = b + G["NODE_CHILDREN_OFF"]
        raw(b + TAG, c0); out += [("slot", c0 + i * CORE, CORE) for i in range(cc)]
        p = c0 + cc * CORE; raw(p, p + 16 * dc); p += 16 * dc; end = p + kvt
        idx = cc
        for _ in range(dc):
            kl = u32(k, p); v = p + 8 + kl; vl = u32(k, v - 4)
            raw(p, v)
            if vl == CORE and idx < 32 and local_ref(k, v): out.append(("slot", v, CORE))
            else: raw(v, v + vl)
            p = v + vl; idx += 1
        return out, end
    raise SystemExit(f"layout: tag {tag:#x} at {b} is not modelled here")

def is_list_root(k, b):
    # a list ROOT holds [count 4][head slot]; a list NODE [value bytes 4][next slot][value slot] — told apart by the CID
    return mem(k, b, 16) == LIST_ROOT_CID[0]
LIST_ROOT_CID = [None]

def slot_image_of(k, blk):   # the image a parent's slot carries for blk (slot_store_root into a scratch slot)
    s = k.f("alloc_block", 4); k.f("slot_store_root", s, blk)
    r = mem(k, s + SHA_OFF, SHA_SIZE); k.f("free_block_off", s); return r

def model_image(k, b):
    """(the image by the definition from b's own bytes, the length of the sealed range [b+TAG, end) it is cut from)"""
    lay, end = layout(k, b); parts = []
    for kind, a, n in lay:
        if kind == "raw": parts.append(mem(k, a, n)); continue
        img = mem(k, a + SHA_OFF, SHA_SIZE)
        if img == bytes(SHA_SIZE) and inner(k, a): img = slot_image_of(k, k.f("eve_slot_child", a))   # deferred
        parts.append(img)
    return b"".join(parts), end - (b + TAG)

def kimage(k, b):
    n = k.f("eve_block_image", b, 0, 0)
    if n <= 0: return None
    d = k.f("alloc_block", k.f("size_to_class", n)); assert d > 0
    r = k.f("eve_block_image", b, d, n); assert r == n, (r, n)
    out = mem(k, d, n); k.f("free_block_off", d); return out

def children(k, b):
    lay, _ = layout(k, b)
    for kind, a, _ in lay:
        if kind == "slot":
            c = k.f("eve_slot_resolve", a)
            if c > 0 and headed(k, c): yield c

def blocks(k, root):
    """every collection block reachable from root, depth first, root first"""
    seen, order, stack = set(), [], [root]
    while stack:
        b = stack.pop()
        if b in seen: continue
        seen.add(b); order.append(b); stack.extend(reversed(list(children(k, b))))
    return order


# ── sample trees (each a function of a fresh kernel: the same steps in every kernel) ───────────────────────────────
def vconj(k, xs, v=None):
    v = v if v is not None else k.f("vec_create")
    for x in xs: v = k.f("vec_conj_off", v, k.box(x))
    return v
def mkmap(k, pairs):
    m = k.f("hm_create")
    for a, b in pairs: m = k.f("hm_assoc_off", m, k.box(a), b(k) if callable(b) else k.box(b))
    return m
def setof(k, xs):
    m = k.f("hm_create")
    for i in xs: m = k.f("hm_assoc_off", m, k.f("tkn", float(i)), k.box(i))
    k.f("hm_set_flag", m, 1); return m
def listof(k, xs):
    r = k.f("list_create")
    for x in reversed(xs): r = k.f("list_conj_off", r, k.box(x))
    return r
def strings_vec(k):   # ["ab" "cd" "ab"]: string children, imaged by their canonical SHA (_slot_image tier 3)
    v = k.f("vec_create")
    for t in (b"ab", b"cd", b"ab"):
        s = k.f("alloc_block", 3); put(k, s, t); st = k.f("string_create", s, len(t)); k.f("free_block_off", s)
        v = k.f("vec_conj_off", v, st)
    return v

SAMPLES = [
    ("map 3 int32 entries", lambda k: mkmap(k, [(i, 10 * i) for i in range(3)]),
     {"map": {i: 10 * i for i in range(3)}}),
    ("map 40 int32 entries", lambda k: mkmap(k, [(i, i) for i in range(40)]), {"map": {i: i for i in range(40)}}),
    ("map 1,000 int32 entries", lambda k: mkmap(k, [(i, 7 * i) for i in range(1000)]),
     {"map": {i: 7 * i for i in range(1000)}}),
    ("vector of 1", lambda k: vconj(k, [5]), {"vec": [5]}),
    ("vector of 33", lambda k: vconj(k, list(range(33))), {"vec": list(range(33))}),
    ("vector of 1,100", lambda k: vconj(k, list(range(1100))), {"vec": list(range(1100))}),
    ("map of vectors", lambda k: mkmap(k, [(i, (lambda i: lambda k: vconj(k, list(range(i, i + 40))))(i)) for i in range(12)]),
     {"mapvec": {i: list(range(i, i + 40)) for i in range(12)}}),
    ("set of 50", lambda k: setof(k, range(50)), {"count": 50}),
    ("list of 5", lambda k: listof(k, [1, 2, 3, 4, 5]), {"listcount": 5, "list": [1, 2, 3, 4, 5]}),
    ("vector of three strings", strings_vec, {"strings": True}),
]


def fresh(path):
    return kd.fresh(path)


# ── I: the image as implemented ───────────────────────────────────────────────────────────────────────────────────
TOT = {"old": 0, "new": 0, "blocks": 0}
def rows_i(path):
    for name, build, _ in SAMPLES:
        k = fresh(path); root = build(k); bl = blocks(k, root)
        bad = []; old = new = 0
        for b in bl:
            want, full = model_image(k, b); got = kimage(k, b)
            nslots = sum(1 for kind, _, _ in layout(k, b)[0] if kind == "slot")
            if got != want: bad.append(f"@{b} tag {u8(k, b + TAG):#x}: kernel {len(got or b'')} B != model {len(want)} B")
            elif sha256(got) != sha(k, b): bad.append(f"@{b}: sha256(image) != its SHA")
            elif len(got) != full - GROW * nslots: bad.append(f"@{b}: {len(got)} B, {full} - {GROW} x {nslots}")
            old += full; new += len(got)
        TOT["old"] += old; TOT["new"] += new; TOT["blocks"] += len(bl)
        row("I", f"{name}: {len(bl)} blocks, kernel image == the definition's, sha256(image) == its SHA, "
                 f"{new:,} image bytes for {old:,} before (x{old / new:.2f})", not bad, "; ".join(bad[:3]))
        del k; gc.collect()
    row("I", f"all samples: {TOT['blocks']} blocks, {TOT['new']:,} image bytes for the {TOT['old']:,} the seal hashed "
             f"before (x{TOT['old'] / TOT['new']:.2f})", True)


# ── P: world-independence (one seal) ──────────────────────────────────────────────────────────────────────────────
def rows_p(path):
    for name, build, _ in SAMPLES:
        k0 = fresh(path); r0 = build(k0); b0 = blocks(k0, r0)
        k1 = fresh(path); r1 = build(k1); b1 = blocks(k1, r1)
        bad = []
        if len(b0) != len(b1): bad.append(f"{len(b0)} blocks in one world, {len(b1)} in the other")
        for x, y in zip(b0, b1):
            if sha(k0, x) != sha(k1, y): bad.append(f"@{x}/@{y} tag {u8(k0, x + TAG):#x}: SHA {sha(k0, x).hex()[:16]} != {sha(k1, y).hex()[:16]}")
            elif kimage(k0, x) != kimage(k1, y): bad.append(f"@{x}/@{y}: images differ")
        row("P", f"{name}: {len(b0)} blocks, SHA and image equal in two fresh kernels", not bad, "; ".join(bad[:3]))
        del k0, k1; gc.collect()
    # the defer flag: a parent's seal folds its deferred slots' images (_ser_deferred) — the eager build's digest
    for name, build, _ in SAMPLES[:7]:
        k = fresh(path); r = build(k); want = sha(k, r)
        k.f("eve_defer_seal_set", 1)
        try: rd = build(k)
        finally: k.f("eve_defer_seal_set", 0)
        zero = sum(1 for b in blocks(k, rd) for kind, a, _ in layout(k, b)[0] if kind == "slot" and inner(k, a)
                   and mem(k, a + SHA_OFF, SHA_SIZE) == bytes(SHA_SIZE))
        row("P", f"{name}: built with eve_defer_seal_set 1 ({zero} slots deferred), root SHA SAME", sha(k, rd) == want and zero > 0,
            f"{sha(k, rd).hex()[:16]} vs {want.hex()[:16]}")
        del k; gc.collect()
    # a child whose own EXTENSION carries a SPEC_ID (HAS_SPEC_ID, not ATTESTED: outside its digest): the slot copies the
    # child's core alone, so the parent seals as with an unstamped twin
    got = []
    for stamp in (0, 1):
        k = fresh(path)
        child = vconj(k, [1, 2, 3])
        if stamp:
            put(k, child + L.EXTCID_SPEC_ID_OFF, bytes(range(1, 33)))
            k.st(child + L.EXTCID_FLAGS_OFF, k.ld(child + L.EXTCID_FLAGS_OFF) | L.EXTCID_F_HAS_SPEC_ID)
        parent = k.f("vec_conj_off", vconj(k, [4]), child)
        node = inner(k, parent + G["VEC_TAIL_OFF"])
        slot = node + G["VEC_NODE_CHILDREN_OFF"] + CORE
        got.append((sha(k, parent), sha(k, node), u32(k, slot + L.EXTCID_FLAGS_OFF), mem(k, slot, CORE)[SHA_OFF:]))
        del k; gc.collect()
    (s0, n0, f0, i0), (s1, n1, f1, i1) = got
    row("P", "a child carrying a SPEC_ID in its extension (HAS_SPEC_ID): its slot holds no HAS bit and the same image, the "
             "tail leaf and the root seal as with an unstamped child", n0 == n1 and s0 == s1 and f0 == f1 and i0 == i1
             and not (f1 & L.EXTCID_F_HAS_SPEC_ID), f"leaf {n0.hex()[:16]} / {n1.hex()[:16]}, slot FLAGS {f0:#x} / {f1:#x}")
    # vec_create writes the empty root's digest as a constant (vec.vs): it must be what a seal of that root writes
    k = fresh(path); r = k.f("vec_create")
    c_sha = sha(k, r); img = kimage(k, r)
    k.f("seal_block", r, G["VEC_ROOT_PAYLOAD"])
    row("P", f"an empty vector from vec_create carries the seal of its image (SHA {c_sha.hex()[:8]}… = seal_block's, = "
             f"sha256 of its {len(img)}-B image)", c_sha == sha(k, r) and c_sha == sha256(img),
        f"constant {c_sha.hex()[:16]} sealed {sha(k, r).hex()[:16]}")
    del k; gc.collect()


# ── A: write -> seal -> image -> adopt -> read ────────────────────────────────────────────────────────────────────
def adopt_into(ka, img, key):
    s = ka.f("alloc_block", ka.f("size_to_class", len(img))); put(ka, s, img)
    kk = ka.f("alloc_block", 3); put(ka, kk, key)
    r = ka.f("eve_block_adopt", s, len(img), kk)
    ka.f("free_block_off", s); ka.f("free_block_off", kk); return r

def key_of(k, b):   # the key a block is stored under: its SHA, a set root's XOR 0xEE...
    return slot_image_of(k, b) if u8(k, b + TAG) == T_MAP else sha(k, b)

def read_back(ka, root, want):
    """the values read through the adopted root, against what was written; '' when they agree"""
    box = lambda v: ka.ld(v + 16)
    if "map" in want:
        if ka.f("hm_count", root) != len(want["map"]): return f"count {ka.f('hm_count', root)}"
        for a, b in want["map"].items():
            v = ka.f("hm_get_off", root, ka.box(a))
            if box(v) != b: return f"get {a} -> {box(v)}, wrote {b}"
    if "vec" in want:
        if ka.f("vec_count", root) != len(want["vec"]): return f"count {ka.f('vec_count', root)}"
        for i, b in enumerate(want["vec"]):
            v = ka.f("vec_nth_off", root, i)
            if box(v) != b: return f"nth {i} -> {box(v)}, wrote {b}"
    if "mapvec" in want:
        for a, xs in want["mapvec"].items():
            vec = ka.f("hm_get_off", root, ka.box(a))
            if ka.f("vec_count", vec) != len(xs): return f"get {a}: count {ka.f('vec_count', vec)}"
            for i, b in enumerate(xs):
                if box(ka.f("vec_nth_off", vec, i)) != b: return f"get {a} nth {i}"
    if "count" in want and ka.f("hm_count", root) != want["count"]: return f"count {ka.f('hm_count', root)}"
    if "listcount" in want:
        if ka.f("list_count", root) != want["listcount"]: return f"count {ka.f('list_count', root)}"
        xs, r = [], root
        for _ in range(want["listcount"]):
            xs.append(box(ka.f("list_first_off", r))); r = ka.f("list_rest", r)
        if xs != want["list"]: return f"elements {xs}, wrote {want['list']}"
    return ""

def rows_a(path):
    for name, build, want in SAMPLES:
        if want.get("strings"): continue   # its strings are value blocks: the A rows cut collection blocks only
        k = fresh(path); root = build(k); bl = blocks(k, root)
        imgs = [(b, kimage(k, b), key_of(k, b)) for b in bl]
        ka = fresh(path)
        adopted, bad = {}, []
        for b, img, key in reversed(imgs):   # leaves first; any order resolves (a child named by content is looked up at read)
            r = adopt_into(ka, img, key)
            if r <= 0: bad.append(f"adopt @{b} tag {img[0]:#x} ({len(img)} B) -> {r}")
            else: adopted[b] = r
        if not bad:
            for b, img, key in imgs:
                a = adopted[b]
                if sha(ka, a) != sha(k, b): bad.append(f"@{b}: adopted SHA differs")
                elif kimage(ka, a) != img: bad.append(f"@{b}: the adopted block re-cuts to another image")
            if not bad:
                why = read_back(ka, adopted[root], want)
                if why: bad.append("read back: " + why)
        row("A", f"{name}: {len(bl)} blocks cut, adopted into a fresh kernel, every SHA and re-cut image equal, "
                 f"the values read back as written", not bad, "; ".join(bad[:3]))
        del k, ka; gc.collect()
    # refusals
    k = fresh(path); v = vconj(k, [7, 8, 9]); node = inner(k, v + G["VEC_TAIL_OFF"]); img = kimage(k, node)
    hole = img[:G["VEC_NODE_CHILDREN_OFF"] - TAG] + bytes(SHA_SIZE) + img[G["VEC_NODE_CHILDREN_OFF"] - TAG + SHA_SIZE:]
    ka = fresh(path)
    row("A", f"a vec node image ({len(hole)} B) whose first slot image is 32 zero bytes (an empty slot) is refused: -6",
        adopt_into(ka, hole, sha256(hole)) == -6, f"{adopt_into(ka, hole, sha256(hole))}")
    m = mkmap(k, [(1, 2)]); img = kimage(k, m)
    row("A", f"a map root image cut short ({len(img) - 1} of {len(img)} B) is refused: -6", adopt_into(ka, img[:-1], sha256(img[:-1])) == -6,
        f"{adopt_into(ka, img[:-1], sha256(img[:-1]))}")
    row("A", "an image under a key it does not hash to is refused: -2", adopt_into(ka, img, bytes(32)) == -2)


def rows_f(path, edn):
    import re
    text = open(edn, encoding="utf-8").read()
    n = 0
    for chunk in re.split(r"\n\{:name ", text)[1:]:
        name = re.match(r'"([^"]+)"', chunk).group(1)
        blocks = re.findall(r'\{:sha "([0-9a-f]{64})" :kind :([a-z-]+) :image "([0-9a-f]*)"\}', chunk)
        if not blocks: continue
        n += 1
        ka = fresh(path); bad = []; adopted = {}
        for sha_hex, kind, img_hex in blocks:
            r = adopt_into(ka, bytes.fromhex(img_hex), bytes.fromhex(sha_hex))
            if r <= 0: bad.append(f"{kind} {sha_hex[:12]} -> {r}")
            else: adopted[sha_hex] = (r, kind, img_hex)
        recut = 0
        for sha_hex, (r, kind, img_hex) in adopted.items():
            if kind == "value": continue
            got = kimage(ka, r); recut += 1
            if got is None or got.hex() != img_hex: bad.append(f"{kind} {sha_hex[:12]}: re-cut image differs")
        row("F", f"fixture {name}: {len(blocks)} blocks adopted, {recut} collection blocks re-cut to the fixture's image",
            not bad, "; ".join(bad[:3]))
        del ka; gc.collect()
    row("F", f"{n} fixture rows with blocks", n > 0)


def main():
    args = sys.argv[1:]
    path = args[0] if args and not args[0].startswith("--") else os.path.join(VS, "src", "vs", "kernel", "wasm", "kernel.wasm")
    only = set(args[args.index("--only") + 1].split(",")) if "--only" in args else None
    k = kd.fresh(path); r = k.f("list_create"); LIST_ROOT_CID[0] = mem(k, r, 16); del k
    t0 = time.perf_counter()
    fx = args[args.index("--fixtures") + 1] if "--fixtures" in args else None
    for name, f in [("I", rows_i), ("P", rows_p), ("A", rows_a), ("F", (lambda p: rows_f(p, fx)) if fx else None)]:
        if f is None or (only and name not in only): continue
        t = time.perf_counter(); f(path); print(f"INFO {name} rows done in {time.perf_counter() - t:.1f} s", flush=True)
    fams = ", ".join(f"{f} {c[0] - c[1]}/{c[0]}" for f, c in sorted(FAMILY.items()))
    print(f"KERNEL-SEAL-IMAGE: {'PASS' if ROWS['fail'] == 0 else 'FAIL'} {ROWS['n'] - ROWS['fail']}/{ROWS['n']} rows ({fams}); "
          f"{time.perf_counter() - t0:.1f} s")
    sys.exit(0 if ROWS["fail"] == 0 else 1)


if __name__ == "__main__":
    main()
