#!/usr/bin/env python3
"""ExtCID v3 — the layout table and the kernel loader every kernel_v3_*.py row imports (IMPL-PLAN.md §5 A5, R-A5.1).
Tooling, not product code: python3 -I, the published `wasmtime` package, one shared memory per world.

THE TABLE. The constants are read at import time from the ONE source, vs/src/vs/kernel/wasm/extcid.vs (invariant A):
every `(wasm/global EXTCID_<NAME> <value>)` there becomes the module attribute EXTCID_<NAME> here. Nothing in this file
restates a width, an offset or a flag value. `--check` proves that table equal to the normative text,
docs/extcid-v3-format.md §2.1 (the core), §2.2 (the extension), §2.3 (FLAGS) and §2.6 (the attested band), and
equal to the copy the .vs deftest asserts (vs/test/vs/extcid_v3_layout_test.vs, its `(def EXTCID_<NAME> <value>)`
forms), to the `(def EXTCID_<NAME> n)` copies a runtime-free namespace keeps (kernel_collections.vs), and to the numbers
program_runtime.vs's rt-extcid-* rows answer (a global-free module: each row names its
EXTCID_* beside its number), and to every literal the global-free modules (program_runtime / boot / slab_io / vars /
closures .vs) annotate `;; EXTCID_<NAME>` (or a comma list, or `A - B` / `A + B` of names and integers): the
expression's value must be a literal on that line, or a (wasm/+ a b) / (wasm/- a b) of literals there. It prints the
count of annotated lines, then `LAYOUT OK`.

THE LOADER. `Kern(path)` instantiates kernel.wasm over a fresh SharedMemory (or a given one); `fresh(path)` adds the slab
salt and eve_bootstrap; `world(path)` is a fresh kernel in its own engine and memory, so two worlds share nothing (the
cross-instance rows: encode in one, decode in the other). Readers decode a 64-byte core (`core`) and an own header
(`own`) by the names above, and `core_ok` / `slot_ok` state §2.1 and §2.4 D as predicates a row asserts.

THE WALKER AND THE MODEL (EXP 2 / EXP 4, R-A5.6). `layout` cuts a block's sealed range into raw bytes and 64-byte slots
by its kind (a map root, a vector root or node, a bitmap node) at its owners' body globals (`G`, read by name from the
kernel sources); `child_image` recomputes the band a slot carries for a child (eve.vs _slot_image's tiers) and `Model`
re-hashes a tree from those alone, as A1's IMAGE row does; `vx` stages a transient push's element slot by slot_store.

Importing it from a row run under python3 -I (sys.path holds neither the script's directory nor the user site):

    import importlib.util, os
    _s = importlib.util.spec_from_file_location("v3_layout", os.path.join(os.path.dirname(os.path.abspath(__file__)), "v3_layout.py"))
    L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)

usage: python3 -I v3_layout.py --check          exit 0 and `LAYOUT OK` iff the three tables agree
       python3 -I v3_layout.py --dump           the table, one `NAME value` per line"""
import ctypes, glob, hashlib, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
EXTCID_VS = os.path.join(VS, "src", "vs", "kernel", "wasm", "extcid.vs")
FORMAT_MD = os.path.join(VS, "docs", "extcid-v3-format.md")
LAYOUT_TEST_VS = os.path.join(VS, "test", "vs", "extcid_v3_layout_test.vs")
PROGRAM_RUNTIME_VS = os.path.join(VS, "src", "vs", "kernel", "wasm", "program_runtime.vs")
# the modules assembled apart from kernel.vs that must stay global-free (toolchain/bake.vs global-free): a layout number
# there is a literal with its extcid.vs name beside it, `<code with the literal>   ;; EXTCID_<NAME>[: why]` — the comment
# opening with one expression or a comma list of them (terms EXTCID_<NAME> or an integer, joined by + / -). Each
# expression's value must be a literal on that line, or a (wasm/+ a b) / (wasm/- a b) of literals there.
ANNOTATED = [os.path.join(VS, "src", "vs", "kernel", "wasm", f + ".vs")
             for f in ("program_runtime", "boot", "slab_io", "vars", "closures")]
# runtime-free namespaces that name extcid.vs's values with extcid.vs's names, `(def EXTCID_<NAME> n)`: each pinned here
PINNED_DEFS = [os.path.join(VS, "src", "vs", "kernel_collections.vs")]
KERNEL_WASM = os.environ.get("V3_KERNEL", os.path.join(VS, "src", "vs", "kernel", "wasm", "kernel.wasm"))

# ── the table, from extcid.vs ─────────────────────────────────────────────────────────────────────────────────────────
_GLOBAL = re.compile(r"\(wasm/global\s+(EXTCID_[A-Z0-9_]+)\s+(-?\d+)\s*\)")

def read_globals(path=EXTCID_VS, pat=_GLOBAL):
    """{name: value} of every EXTCID_* constant the file defines; a name defined twice is an error (invariant A)"""
    out = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            code = line.split(";;", 1)[0]
            for name, val in pat.findall(code):
                if name in out: raise ValueError(f"{path}: {name} defined twice")
                out[name] = int(val)
    return out

TABLE = read_globals()
globals().update(TABLE)

# ── the readers ───────────────────────────────────────────────────────────────────────────────────────────────────────
def u8(b, o): return b[o]
def u32(b, o): return int.from_bytes(b[o:o + 4], "little")
def u48(b, o): return int.from_bytes(b[o:o + EXTCID_INNER_SIZE], "little")

def core(b, at=0):
    """the 64-byte core at b[at:] (an own header's first 64 bytes or a whole slot), decoded by §2.1's names"""
    c = b[at:at + EXTCID_CORE]
    return {"page_cid": c[EXTCID_PAGE_CID_OFF:EXTCID_PAGE_CID_OFF + EXTCID_PAGE_CID_SIZE],
            "inner": u48(c, EXTCID_INNER_OFF),
            "version": c[EXTCID_VERSION_OFF],
            "rsv23": c[EXTCID_VERSION_OFF + 1],
            "flags": u32(c, EXTCID_FLAGS_OFF),
            "rsv28": c[EXTCID_FLAGS_OFF + EXTCID_FLAGS_SIZE:EXTCID_SHA_OFF],
            "sha": c[EXTCID_SHA_OFF:EXTCID_SHA_OFF + EXTCID_SHA_SIZE]}

def own(b, at=0):
    """the 256-byte own header at b[at:]: the core, plus the extension bands (§2.2)"""
    h = core(b, at); x = b[at:at + EXTCID_OWN]
    for nm, off, sz in (("epoch", EXTCID_EPOCH_OFF, EXTCID_EPOCH_SIZE), ("spec_id", EXTCID_SPEC_ID_OFF, EXTCID_SPEC_ID_SIZE),
                        ("group", EXTCID_GROUP_OFF, EXTCID_GROUP_SIZE), ("principal", EXTCID_PRINCIPAL_OFF, EXTCID_PRINCIPAL_SIZE),
                        ("evaluator", EXTCID_EVALUATOR_OFF, EXTCID_EVALUATOR_SIZE), ("prev_root", EXTCID_PREV_ROOT_OFF, EXTCID_PREV_ROOT_SIZE),
                        ("spare", EXTCID_SPARE_OFF, EXTCID_SPARE_SIZE)):
        h[nm] = x[off:off + sz]
    h["ext"] = x[EXTCID_EXT_OFF:EXTCID_OWN]
    h["attest"] = x[EXTCID_ATTEST_OFF:EXTCID_ATTEST_OFF + EXTCID_ATTEST_SIZE]
    return h

def core_ok(h, blk):
    """§2.1 for an own header read at slab offset blk: its INNER_OFFSET is blk, VERSION 3, bytes 23 and 28..31 zero,
    FLAGS holds ACTIVE and no bit of 12..31. Answers [] or the list of what failed."""
    bad = []
    if h["inner"] != blk: bad.append(f"inner {h['inner']} != {blk}")
    if h["version"] != EXTCID_VERSION: bad.append(f"version {h['version']}")
    if h["rsv23"] != 0: bad.append(f"byte23 {h['rsv23']}")
    if any(h["rsv28"]): bad.append("bytes28..31 " + h["rsv28"].hex())
    if not h["flags"] & EXTCID_F_ACTIVE: bad.append(f"flags {h['flags']} without ACTIVE")
    if h["flags"] & (EXTCID_F_ZERO & 0xFFFFFFFF): bad.append(f"flags {h['flags']:#x} beyond bit 11")
    return bad

def ext_ok(h):
    """§2.2's closing line and invariant G: a header without EXT has 64..255 zero; with EXT, the spare band is zero"""
    if not h["flags"] & EXTCID_F_EXT:
        return [] if not any(h["ext"]) else ["64..255 nonzero without EXT"]
    return [] if not any(h["spare"]) else ["spare band nonzero"]

def slot_ok(s, child_hdr, child_off):
    """§2.1's slot column and §2.4 D for the 64-byte slot s referencing the block at child_off whose own header is
    child_hdr: INNER_OFFSET names the child, VERSION 3, reserved bytes zero, FLAGS only ACTIVE and the seal-equality
    bits (the child's), the SHA the child's own (or all zero while deferred)."""
    bad = []
    if s["inner"] != child_off: bad.append(f"slot inner {s['inner']} != {child_off}")
    if s["version"] != EXTCID_VERSION: bad.append(f"slot version {s['version']}")
    if s["rsv23"] != 0 or any(s["rsv28"]): bad.append("slot reserved bytes nonzero")
    if s["flags"] & ~EXTCID_F_SLOT & 0xFFFFFFFF: bad.append(f"slot flags {s['flags']:#x} beyond ACTIVE|SEQ")
    if (s["flags"] & EXTCID_F_SEQ_ALL) != (child_hdr["flags"] & EXTCID_F_SEQ_ALL): bad.append("slot seq bits != child's")
    if any(s["sha"]) and s["sha"] != child_hdr["sha"]: bad.append("slot sha != child's own sha")
    return bad

# ── the loader (vs/test-xfail/retirement-epochs/kernel_direct.py's Kern, the loader kernel_merkle_eq.py uses) ─────────
_w = None
def _wasmtime():
    global _w
    if _w is None:
        import wasmtime as w
        from wasmtime import _ffi
        def _as_extern(self):
            u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
            return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
        w.SharedMemory._as_extern = _as_extern
        _w = w
    return _w

def mk_engine():
    w = _wasmtime()
    c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
    return w.Engine(c)

def mk_memory(engine, lo=2048, hi=32768):
    w = _wasmtime()
    return w.SharedMemory(engine, w.MemoryType(w.Limits(lo, hi), shared=True))

class Kern:
    """kernel.wasm over one shared memory (env.memory); f(name, *args) calls an export"""
    def __init__(self, path=KERNEL_WASM, engine=None, mem=None, module=None):
        w = _wasmtime()
        self.path = path
        self.engine = engine or mk_engine()
        self.module = module or w.Module.from_file(self.engine, path)
        self.mem = mem if mem is not None else mk_memory(self.engine)
        self.store = w.Store(self.engine)
        linker = w.Linker(self.engine); linker.define(self.store, "env", "memory", self.mem)
        self.inst = linker.instantiate(self.store, self.module)
        self.ex = self.inst.exports(self.store)
    def has(self, n): return n in self.ex
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def base(self): return ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
    def read(self, off, n): return ctypes.string_at(self.base() + off, n)
    def write(self, off, data): ctypes.memmove(self.base() + off, data, len(data))
    def _p(self, off): return ctypes.cast(self.base() + off, ctypes.POINTER(ctypes.c_int32))
    def ld(self, off): return self._p(off)[0]
    def st(self, off, v): self._p(off)[0] = v
    def set_salt(self, at=592, n=32):
        # the slab salt bytes kernel_direct.py seeds before eve_bootstrap
        self.write(at, os.urandom(n))
    # §2 by name, at a slab offset
    def core(self, off): return core(self.read(off, EXTCID_CORE))
    def own(self, off): return own(self.read(off, EXTCID_OWN))
    def sha(self, blk): return self.read(blk + EXTCID_SHA_OFF, EXTCID_SHA_SIZE)
    def flags(self, blk): return u32(self.read(blk + EXTCID_FLAGS_OFF, EXTCID_FLAGS_SIZE), 0)
    def slot_at(self, parent, body_off, i=0):
        """the slab offset of slot i of a run of slots beginning at body_off in the block at parent (§2.4 D: +64 apiece)"""
        return parent + body_off + i * EXTCID_CORE
    def tag(self, blk): return self.read(blk + EXTCID_OWN, 1)[0]
    def box(self, v):
        """an INT32 box block (kernel_direct.py's): its CID by eve_int32_cid, the value @16"""
        b = self.f("alloc_block", 3); assert b > 0, b
        self.f("eve_int32_cid", b); self.write(b + 16, (v & 0xFFFFFFFF).to_bytes(4, "little")); return b

def fresh(path=KERNEL_WASM, engine=None, mem=None):
    k = Kern(path, engine=engine, mem=mem); k.set_salt()
    r = k.f("eve_bootstrap")
    assert r == 1, f"eve_bootstrap -> {r}"
    return k

def world(path=KERNEL_WASM):
    """a fresh kernel with its own engine and memory: two worlds share no byte"""
    return fresh(path)

# ── the v3 walker and the independent image model (EXP 2 / EXP 4's; A1's kernel_v3_slot.py IMAGE rule) ──────────────
# Every ExtCID width is the table above; every body position is its owner's global, read by name from the kernel sources
# (G), never restated. Reads go through k.base(), so any loader with base() / ld() / f() serves (Kern, kernel_direct.py's).
KDIR = os.path.join(VS, "src", "vs", "kernel", "wasm")
_BODY = {}
_BODY_RE = re.compile(r"\(wasm/global\s+([A-Z][A-Z0-9_]*)\s+(?::-\s+:i64\s+)?(-?\d+|0x[0-9a-fA-F]+)N?\s*\)")
def G(n):
    """an owner's global by name: its first definition in kernel/wasm/*.vs, in file order (A1's reader)"""
    if not _BODY:
        for f in sorted(glob.glob(os.path.join(KDIR, "*.vs"))):
            for ln in open(f, encoding="utf-8"):
                for nm, v in _BODY_RE.findall(ln.split(";;", 1)[0]): _BODY.setdefault(nm, int(v, 0))
    return _BODY[n]
def cid(name):
    """the 16-byte CID whose halves are the globals <name>_LO / <name>_HI"""
    return struct.pack("<qq", G(name + "_LO"), G(name + "_HI"))
FLOAT64_CID = bytes([0xF6] * 8 + [0xF4] * 8)                    # runtime_box_f64's CID (a literal there, no global)
FLAT_TYPEKEYS = (0x6b657977, 0x6269676e, 0x62646563, 0x7261746f, 0x6b776c66, 0x63686c66)   # eve.vs _slot_flat_kind's

def mem(k, off, n): return ctypes.string_at(k.base() + off, n)
def put(k, off, data): ctypes.memmove(k.base() + off, data, len(data))
def ku32(k, off): return u32(mem(k, off, 4), 0)
def sha256(b): return hashlib.sha256(b).digest()
def xor_ee(b): return bytes(x ^ 0xEE for x in b)
def region_base(off): return G("HEADER_SIZE") + (off - G("HEADER_SIZE")) // G("REGION_SIZE") * G("REGION_SIZE")
def asize(k, off): return ku32(k, region_base(off) + G("PHV2_BLOCK_SIZE"))
def tag_of(k, b): return mem(k, b + EXTCID_OWN, 1)[0]
def own_sha(k, b): return mem(k, b + EXTCID_SHA_OFF, EXTCID_SHA_SIZE)

def headed(k, c):
    """a live ExtCID-headed block (eve.vs _hdr_live, _slot_image tier 1): INNER_OFFSET names it, VERSION 3, ACTIVE"""
    if c < G("HEADER_SIZE"): return False
    h = core(mem(k, c, EXTCID_CORE))
    return h["inner"] == c and h["version"] == EXTCID_VERSION and bool(h["flags"] & EXTCID_F_ACTIVE)
def is_set_root(k, b):
    return (tag_of(k, b) == G("T_MAP") and mem(k, b, 16) == cid("MAP_ROOT_CID")
            and bool(mem(k, b + G("ROOT_FLAGS_OFF"), 1)[0] & 1))
def key_of(k, b):
    """the band a parent's slot carries for headed block b: its own SHA, a set root's XOR 0xEE… (tier 1)"""
    return xor_ee(own_sha(k, b)) if is_set_root(k, b) else own_sha(k, b)
def is_vec_root(k, b): return mem(k, b, 8) == struct.pack("<q", G("VEC_ROOT_CID_LO"))
def vec_cap(k, n):
    a = asize(k, n)
    return 32 if a < G("VEC_NODE_CHILDREN_OFF") + EXTCID_CORE else min(32, (a - G("VEC_NODE_CHILDREN_OFF")) // EXTCID_CORE)
def vec_occupied(k, n):
    c = vec_cap(k, n)
    while c and not mem(k, n + G("VEC_NODE_CHILDREN_OFF") + (c - 1) * EXTCID_CORE + EXTCID_VERSION_OFF, 1)[0]: c -= 1
    return c
def kv_is_slot(k, v):
    """eve.vs _ser_is_local_ref: the EXTCID_CORE-byte kv value at v is a local child reference (slot_store's slot)"""
    c = core(mem(k, v, EXTCID_CORE))
    if c["inner"] >> 32 or c["version"] != EXTCID_VERSION or c["rsv23"] or any(c["rsv28"]): return False
    if c["flags"] & ~EXTCID_F_SEQ_ALL & 0xFFFFFFFF != EXTCID_F_ACTIVE: return False
    return not any(c["page_cid"]) or k.f("eve_slot_resolve", v) > 0

def kv_entries(k, b):
    """a bitmap node's kv entries in order: (key bytes, value offset, value length, is-slot)"""
    cc, dc = bin(ku32(k, b + G("NODE_NODE_BM_OFF"))).count("1"), bin(ku32(k, b + G("NODE_DATA_BM_OFF"))).count("1")
    p, out = b + G("NODE_CHILDREN_OFF") + cc * EXTCID_CORE + dc * 16, []
    for j in range(dc):
        kl = ku32(k, p); v = p + 8 + kl; vl = ku32(k, v - 4)
        out.append((mem(k, p + 4, kl), v, vl, vl == EXTCID_CORE and cc + j < 32 and kv_is_slot(k, v)))
        p = v + vl
    return out

def layout(k, b):
    """([(kind, offset, length)], end) over b's sealed range [b + OWN, end): 'raw' bytes and 'slot' 64-byte cores — the
    tag and payload by kind (a map root, a vector root, a vector node, a bitmap node: IMPL-PLAN.md §2.6, A1's image)"""
    t, P, C, out = tag_of(k, b), b + EXTCID_OWN + 1, EXTCID_CORE, [("raw", b + EXTCID_OWN, 1)]
    def raw(a, z):
        if z > a: out.append(("raw", a, z - a))
    def slot(a): out.append(("slot", a, C))
    if t == G("T_MAP"):
        s = b + G("ROOT_CHILD_OFF"); end = P + G("ROOT_PAYLOAD_SIZE")
        raw(P, s); slot(s); raw(s + C, end)
    elif t == G("T_VEC") and is_vec_root(k, b):
        ta, tr = b + G("VEC_TAIL_OFF"), b + G("VEC_TRIE_OFF"); end = P + G("VEC_ROOT_PAYLOAD")
        raw(P, ta); slot(ta); raw(ta + C, tr); slot(tr); raw(tr + C, end)
    elif t == G("T_VEC"):
        s0 = b + G("VEC_NODE_CHILDREN_OFF"); n = vec_occupied(k, b); end = s0 + n * C
        raw(P, s0)
        for i in range(n): slot(s0 + i * C)
    elif t == G("T_HAMT_NODE_BITMAP"):
        cc, dc = bin(ku32(k, b + G("NODE_NODE_BM_OFF"))).count("1"), bin(ku32(k, b + G("NODE_DATA_BM_OFF"))).count("1")
        s0 = b + G("NODE_CHILDREN_OFF"); raw(P, s0)
        for i in range(cc): slot(s0 + i * C)
        p = s0 + cc * C; raw(p, p + dc * 16)
        end = p + dc * 16 + (ku32(k, b + G("NODE_KVTOTAL_OFF")) & 0xFFFF)
        p += dc * 16
        for _kb, v, vl, is_slot in kv_entries(k, b):
            raw(p, v)
            if is_slot: slot(v)
            else: raw(v, v + vl)
            p = v + vl
        raw(p, end)
    else:
        raise AssertionError(f"layout: tag {t:#x} at {b} is not modelled here")
    return out, end

def slots(k, b): return [a for kind, a, _n in layout(k, b)[0] if kind == "slot"]

def child_image(k, c):
    """THE MODEL of the 32-byte image a slot carries for child c (eve.vs _slot_image's tiers, recomputed here): tier 1 a
    headed block's key_of; tier 2 an INT32 / FLOAT64 box [CID][payload][zeros]; tier 3 a STRING_LEAF and a kernel keyword
    SHA-256([CID][count][0:4][bytes]); tier 3b a flat value SHA-256([typekey][0:12][count][0 | a char's code point][bytes])"""
    if headed(k, c): return key_of(k, c)
    h = mem(k, c, 24)
    if h[:16] == cid("INT32_TYPE_CID"): return h[:20] + bytes(12)
    if h[:16] == FLOAT64_CID: return h[:24] + bytes(8)
    n = u32(h, 16)
    if h[:16] == cid("STRING_LEAF_CID") or (h[:16] == cid("KEYWORD_CID") and n >= 2
                                           and mem(k, c + 24, 1)[0] == G("KEYWORD_LEAD_BYTE")):
        return sha256(h[:20] + bytes(4) + mem(k, c + 24, n))
    tk = u32(h, 0)
    if tk in FLAT_TYPEKEYS:
        return sha256(h[:4] + bytes(12) + h[16:20] + (h[20:24] if tk == G("EVE_TK_CHLF") else bytes(4)) + mem(k, c + 24, n))
    raise AssertionError(f"child_image: the kind of block {c} (head {h[:16].hex()}) is not modelled here")

def slot_image(k, s):
    """the image slot s carries: its SHA, or — deferred (INNER set, SHA zero) — its child's, as the seal folds it"""
    sha = mem(k, s + EXTCID_SHA_OFF, EXTCID_SHA_SIZE)
    if core(mem(k, s, EXTCID_CORE))["inner"] and not any(sha): return child_image(k, k.f("eve_slot_child", s))
    return sha

def image(k, b):
    """(THE SEAL IMAGE of b from its bytes: the tag and payload, each slot as the image it carries; b's slot offsets)"""
    lay, _end = layout(k, b); out, sl = bytearray(), []
    for kind, a, n in lay:
        if kind == "raw": out += mem(k, a, n)
        else: out += slot_image(k, a); sl.append(a)
    return bytes(out), sl

class Model:
    """the independent re-hash (MD-0's C5, ExtCID v3): walk(root) answers the root's band from the model alone and lists
    in .bad every block whose own SHA is not SHA-256(image) and every slot whose band is not the model's image of its child"""
    def __init__(self, k): self.k, self.bad, self.seen = k, [], {}
    def walk(self, b):
        k = self.k
        if b in self.seen: return self.seen[b]
        img, sl = image(k, b); h = sha256(img)
        if h != own_sha(k, b): self.bad.append(f"block {b}: own SHA {own_sha(k, b).hex()[:12]} != SHA-256(image) {h.hex()[:12]}")
        for s in sl:
            c = core(mem(k, s, EXTCID_CORE))["inner"]
            if not c: continue
            want = self.walk(c) if headed(k, c) else child_image(k, c)
            if slot_image(k, s) != want: self.bad.append(f"slot {s}: band {slot_image(k, s).hex()[:12]} != model {want.hex()[:12]}")
        self.seen[b] = r = xor_ee(h) if is_set_root(k, b) else h
        return r
    def image(self, c): return child_image(self.k, c)

def vx(k, val):
    """an element's 64-byte slot (vec_transient.vs vec_push_mut's ABI: the EXTCID_CORE bytes it copies), by slot_store"""
    s = k.f("alloc_block", 4); assert s > 0, s
    k.f("slot_store", s, val); return s

# ── --check: the table against FORMAT.md and the deftest's copy ──────────────────────────────────────────────────────
def _section(text, head):
    m = re.search(r"^### " + re.escape(head) + r".*?$(.*?)(?=^### |\Z)", text, re.S | re.M)
    if not m: raise ValueError(f"FORMAT.md: no section {head}")
    return m.group(1)

def _rows(sec):
    return [[c.strip() for c in ln.strip().strip("|").split("|")] for ln in sec.splitlines()
            if ln.startswith("|") and not ln.startswith("|---") and not ln.startswith("| bytes") and not ln.startswith("| bit")]

def _span(cell):
    a, _, b = cell.partition("..")
    a = int(a); b = int(b) if b else a
    return a, b - a + 1

def format_table(path=FORMAT_MD):
    """the layout FORMAT.md states, as {EXTCID name: value}"""
    t = open(path, encoding="utf-8").read()
    want = {}
    core_names = {"PAGE_CID": "PAGE_CID", "INNER_OFFSET": "INNER", "VERSION": "VERSION", "FLAGS": "FLAGS", "SHA-256": "SHA"}
    end = 0
    for r in _rows(_section(t, "2.1")):
        off, size = _span(r[0]); end = max(end, off + size)
        if r[1] == "reserved": continue
        n = core_names[r[1]]
        want[f"EXTCID_{n}_OFF"] = off
        if n not in ("VERSION",): want[f"EXTCID_{n}_SIZE"] = size
        if n == "VERSION":
            if r[2] != r[3]: raise ValueError(f"FORMAT.md §2.1: own VERSION {r[2]} != slot VERSION {r[3]}")
            want["EXTCID_VERSION"] = int(r[2])
    want["EXTCID_CORE"] = end
    ext_names = {"EPOCH": "EPOCH", "SPEC_ID": "SPEC_ID", "GROUP_ROOT": "GROUP", "PRINCIPAL_COMMIT": "PRINCIPAL",
                 "EVALUATOR": "EVALUATOR", "PREV_ROOT": "PREV_ROOT", "spare": "SPARE"}
    ext = _rows(_section(t, "2.2")); first = None
    for r in ext:
        off, size = _span(r[0])
        if int(r[2]) != size: raise ValueError(f"FORMAT.md §2.2 {r[1]}: bytes {r[0]} but size {r[2]}")
        n = ext_names[r[1]]
        want[f"EXTCID_{n}_OFF"] = off; want[f"EXTCID_{n}_SIZE"] = size
        first = off if first is None else min(first, off); end = max(end, off + size)
    want["EXTCID_EXT_OFF"] = first
    want["EXTCID_OWN"] = end
    # §2.6: hdr[a..b] is the attested band
    m = re.search(r"`hdr\[(\d+)\.\.(\d+)\]` is", _section(t, "2.6"))
    a, b = int(m.group(1)), int(m.group(2))
    want["EXTCID_ATTEST_OFF"] = a; want["EXTCID_ATTEST_SIZE"] = b - a + 1
    bits = {}
    for r in _rows(_section(t, "2.3")):
        if r[2] == "—":   # bits a..b must be zero
            lo, n = _span(r[0]); bits["_ZERO"] = ((1 << 32) - (1 << lo)) & 0xFFFFFFFF
            if lo + n != 32: raise ValueError("FORMAT.md §2.3: the must-be-zero bits do not reach bit 31")
            continue
        names = [x.strip() for x in r[2].split(",")]; vals = [int(x) for x in r[1].split(",")]
        lo, n = _span(r[0])
        if len(names) != n or len(vals) != n: raise ValueError(f"FORMAT.md §2.3 row {r}")
        for i, (nm, v) in enumerate(zip(names, vals)):
            if v != 1 << (lo + i): raise ValueError(f"FORMAT.md §2.3 {nm}: value {v} at bit {lo + i}")
            bits[nm] = v
    for nm, v in bits.items():
        if nm != "_ZERO": want[f"EXTCID_F_{nm}"] = v
    want["EXTCID_F_ZERO"] = bits["_ZERO"] - (1 << 32)   # an i32 global: 0xFFFFF000 is -4096
    want["EXTCID_F_SEQ_POS"] = bits["DBL"] | bits["IDENT"]
    want["EXTCID_F_SEQ_ALL"] = bits["DBL"] | bits["IDENT"] | bits["ALIAS"] | bits["XREP"]
    want["EXTCID_F_SLOT"] = bits["ACTIVE"] | want["EXTCID_F_SEQ_ALL"]
    want["EXTCID_F_HAS_ALL"] = sum(v for nm, v in bits.items() if nm.startswith("HAS_"))
    return want

_DEF = re.compile(r"\(def\s+(?:\^:private\s+)?(EXTCID_[A-Z0-9_]+)\s+(-?\d+)\s*\)")
# program_runtime.vs's layout rows: (wasm/defn rk_extcid_x {:export "prog:vs.core/rt-extcid-x"} [] (cbox_i32 N))   ;; EXTCID_X
_ROW = re.compile(r'\{:export "prog:vs\.core/rt-extcid-[a-z-]+"\}\s*\[\]\s*\(cbox_i32 (-?\d+)\)\)\s*;;\s*(EXTCID_[A-Z0-9_]+)')

_TERM = r"(?:EXTCID_[A-Z0-9_]+|\d+)"
_EXPR = re.compile(r"\s*(" + _TERM + r"(?:\s*[-+]\s*" + _TERM + r")*)\s*")
_INT = re.compile(r"(?<![\w.$])-?\d+(?![\w.])")
_BIN = re.compile(r"\(wasm/([-+])\s+(-?\d+)\s+(-?\d+)\)")

def _strip_strings(code):
    return re.sub(r'"(?:\\.|[^"\\])*"', '""', code)

def annotations(text):
    """[(line number, [(expression, value)], {the line's literal values})] for every code line whose comment opens with
    EXTCID expressions"""
    out = []
    for no, line in enumerate(text.splitlines(), 1):
        code, sep, cm = line.partition(";;")
        if not sep or not code.strip() or "EXTCID_" not in cm: continue
        exprs, rest = [], cm
        while True:
            m = _EXPR.match(rest)
            if not m or "EXTCID_" not in m.group(1): break
            exprs.append(m.group(1)); rest = rest[m.end():]
            if not rest.startswith(","): break
            rest = rest[1:]
        if not exprs: continue
        vals = []
        for e in exprs:
            toks = re.findall(r"[-+]|" + _TERM, e); v, sign = 0, 1
            for t in toks:
                if t in "+-": sign = 1 if t == "+" else -1
                else: v += sign * (TABLE.get(t, 0) if t.startswith("EXTCID_") else int(t))
            vals.append((e, v))
        c = _strip_strings(code)
        lits = {int(x) for x in _INT.findall(c)}
        lits |= {int(a) + int(b) if op == "+" else int(a) - int(b) for op, a, b in _BIN.findall(c)}
        out.append((no, vals, lits))
    return out

ANN_COUNT = [0]

def check():
    fails = []; ANN_COUNT[0] = 0
    want = format_table()
    for n in sorted(set(want) | set(TABLE)):
        if n not in TABLE: fails.append(f"FORMAT.md states {n} = {want[n]}; extcid.vs has no {n}")
        elif n not in want: fails.append(f"extcid.vs defines {n} = {TABLE[n]}; FORMAT.md states none")
        elif want[n] != TABLE[n]: fails.append(f"{n}: extcid.vs {TABLE[n]} != FORMAT.md {want[n]}")
    # the bands tile the header with no gap and no overlap: core then extension, PAGE_CID .. spare
    bands = sorted((TABLE[f"EXTCID_{n}_OFF"], TABLE[f"EXTCID_{n}_SIZE"], n) for n in
                   ("PAGE_CID", "INNER", "FLAGS", "SHA", "EPOCH", "SPEC_ID", "GROUP", "PRINCIPAL", "EVALUATOR", "PREV_ROOT", "SPARE"))
    at = 0
    for off, sz, n in bands:
        if off < at: fails.append(f"band {n} @{off} overlaps the band before it (ends {at})")
        at = max(at, off + sz)
    if at != TABLE["EXTCID_OWN"]: fails.append(f"bands end at {at}, own header is {TABLE['EXTCID_OWN']}")
    if TABLE["EXTCID_SHA_OFF"] + TABLE["EXTCID_SHA_SIZE"] != TABLE["EXTCID_CORE"]: fails.append("the SHA does not end the core")
    if TABLE["EXTCID_EXT_OFF"] != TABLE["EXTCID_CORE"]: fails.append("the extension does not begin where the core ends")
    if TABLE["EXTCID_ATTEST_OFF"] + TABLE["EXTCID_ATTEST_SIZE"] != TABLE["EXTCID_PREV_ROOT_OFF"]: fails.append("the attested band does not end at PREV_ROOT (invariant F)")
    # the deftest's copy: every EXTCID_* it defines has extcid.vs's value
    if os.path.exists(LAYOUT_TEST_VS):
        tv = read_globals(LAYOUT_TEST_VS, _DEF)
        if not tv: fails.append(f"{LAYOUT_TEST_VS}: no (def EXTCID_* n) forms")
        for n, v in tv.items():
            if TABLE.get(n) != v: fails.append(f"extcid_v3_layout_test.vs {n} = {v}; extcid.vs {TABLE.get(n)}")
    else:
        fails.append(f"missing {LAYOUT_TEST_VS}")
    for path in PINNED_DEFS:
        for n, v in read_globals(path, _DEF).items():
            if TABLE.get(n) != v: fails.append(f"{os.path.basename(path)} {n} = {v}; extcid.vs {TABLE.get(n)}")
    # every annotated literal of the global-free modules: its expression's value is on the line
    for path in ANNOTATED:
        if not os.path.exists(path): continue
        for no, vals, lits in annotations(open(path, encoding="utf-8").read()):
            ANN_COUNT[0] += 1
            for e, v in vals:
                if any(t not in TABLE for t in re.findall(r"EXTCID_[A-Z0-9_]+", e)):
                    fails.append(f"{os.path.basename(path)}:{no}: ;; {e} names no extcid.vs constant")
                elif v not in lits:
                    fails.append(f"{os.path.basename(path)}:{no}: ;; {e} = {v}, but the line's literals are {sorted(lits)}")
    # the program runtime's rt-extcid-* rows (a global-free module answers each value as a number): extcid.vs's values
    rows = _ROW.findall(open(PROGRAM_RUNTIME_VS, encoding="utf-8").read())
    if not rows: fails.append("program_runtime.vs: no rt-extcid-* rows")
    for v, n in rows:
        if TABLE.get(n) != int(v): fails.append(f"program_runtime.vs rt-extcid row {n} = {v}; extcid.vs {TABLE.get(n)}")
    return fails

def main(argv):
    if "--dump" in argv:
        for n in sorted(TABLE): print(n, TABLE[n])
        return 0
    if "--check" in argv:
        fails = check()
        for f in fails: print("FAIL " + f)
        print(f"annotated literals: {ANN_COUNT[0]} lines in program_runtime / boot / slab_io / vars / closures, each the value its ;; EXTCID_* names")
        print("LAYOUT OK" if not fails else f"LAYOUT FAIL {len(fails)}")
        return 0 if not fails else 1
    print(__doc__); return 2

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
