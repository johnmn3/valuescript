#!/usr/bin/env python3
"""ExtCID v3, work A3 — the collections at the 64-byte stride (IMPL-PLAN.md §5 A3; R-A3.1, R-A3.4, R-A3.7, and the
rule-25 defect sstruct.vs struct_set). Tooling, not product code: python `wasmtime` over kernel.wasm alone, through A5's
loader (v3_layout.py). Every offset is a NAME: the ExtCID ones from extcid.vs (v3_layout's table), each collection's from
its own module's globals, read here from hamt.vs / list.vs / atom.vs / lazy.vs / alloc.vs / eve.vs (invariant A).

  NODE    a 33-key map (int keys, int values, every one a box_i32 block): from the root, every bitmap node's child slots
          read at NODE_CHILDREN_OFF + i·EXTCID_CORE are v3 slots of the child they name (§2.1's slot column, A5's
          slot_ok, against the child's own header, §2.1 core_ok); every inline value is a 64-B slot (vlen EXTCID_CORE)
          naming its live box; the walk meets 33 entries; every key reads back through hm_get_off. A 2,000-key map's root
          node has 32 children and no inline entry, and its block is the class the hamt.vs layout comment states:
          269 + 32·64 = 2,317 B → class 12, 3,200 B.
  ROOT    the 33-key map's root: its own header §2.1 / invariant G (no EXT); the root child slot at ROOT_CHILD_OFF
          (261..324) a v3 slot of the root node; ROOT_BLOCK_SIZE = ROOT_CHILD_OFF + EXTCID_CORE (325) = ROOT_FLAGS_OFF,
          ROOT_META_OFF 332, both 0 on a fresh root and outside the seal (hm_set_flag changes the byte @325 and neither
          the SHA nor the slot); the root's SHA = SHA-256([T_MAP][count][the child's SHA]) (§2.6).
  LIST    (list 1 2 1 m) built by list_conj_off: the root's head slot and every node's next slot (LNODE_NEXT_OFF,
          261..324) are v3 slots of the next node (their seal-equality bits the node's own plus IDENT: MD-1 tier 1
          for a list node), the tail's all zero; every node's vlen is EXTCID_CORE and its value
          region at LNODE_HEADER_SIZE (325) begins with a v3 64-B core — VERSION 3 at +22 of the region — whose
          INNER_OFFSET is the element's block (a live block, alloc_kstat_block_free 0; the box_i32's type-CID @0..15)
          and whose SHA is the element's image (the map's own SHA; two boxes of one value, one SHA) (R-A3.7, A0's Q1
          ruling); list_first_off answers the element's block itself; the root's SHA = SHA-256([T_LIST][count][head
          SHA]); the kernel exports no list_conj (the inline-copy writer is gone).
  ATOM    an atom over a 64-B slot (slot_store_root): its block is ATOM_CLASS_IDX's class and holds the slot at
          ATOM_EXTCID_OFF; atom_deref copies those 64 bytes; atom_cas on an equal expected slot commits and leaves the
          aux words ATOM_AUX0_OFF / ATOM_AUX1_OFF (fenced 0xA5) and every byte past the slot untouched; a stale expected
          slot loses.
  LAZY    a chunk-data block (lazy_chunk_data_create): its class is LAZY_CHUNK_DATA_CLASS and holds 24 + 32·64 bytes;
          lazy_chunk_data_set writes slot i at LAZY_CHUNK_DATA_OFF + i·EXTCID_CORE, a v3 slot of its box, and slot i+1's
          fenced bytes stay.
  STRUCT  sstruct.vs struct_set writes nothing outside the block it returns: a 2-field int struct (stride 16, a 272-B
          block in a 288-B class) set by struct_set leaves every byte of the slab past the slab header, the new block's
          page header and the new block itself as it was (the v2 copy ran 248 B past the body: 232 B into the next
          block), and the copy holds the source's fields with the one field replaced.

usage: python3 -I vs/test/core-census/kernel_v3_hamt.py [NODE ROOT LIST ATOM LAZY STRUCT]   (default: all)
       V3_KERNEL=<kernel.wasm> picks the kernel (default vs/src/vs/kernel/wasm/kernel.wasm). Prints `<ROW> PASS` or
       `<ROW> FAIL` per row and exits 0 only when every row run passed."""
import ctypes, hashlib, importlib.util, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)

KDIR = os.path.join(L.VS, "src", "vs", "kernel", "wasm")
_G = re.compile(r"\(wasm/global\s+([A-Za-z0-9_-]+)\s+(-?0x[0-9A-Fa-f]+|-?\d+)\s*\)")

def module_globals(fname):
    """{name: value} of every plain integer global the kernel module defines (code only, `;` comments dropped)"""
    out = {}
    with open(os.path.join(KDIR, fname), encoding="utf-8") as f:
        for line in f:
            for name, val in _G.findall(line.split(";", 1)[0]):
                out.setdefault(name, int(val, 0))
    return out

H = module_globals("hamt.vs")
LS = module_globals("list.vs")
AT = module_globals("atom.vs")
LZ = module_globals("lazy.vs")
AL = module_globals("alloc.vs")
EV = module_globals("eve.vs")
SS = module_globals("sstruct.vs")
T_MAP, T_LIST = EV["T_MAP"], EV["T_LIST"]
T_BITMAP, T_COLL = EV["T_HAMT_NODE_BITMAP"], EV["T_HAMT_NODE_COLLISION"]

ok_all = True
def row(name, bad):
    """bad: [] or the list of what failed"""
    global ok_all
    if bad:
        ok_all = False
        print(f"{name} FAIL", flush=True)
        for b in bad[:12]: print(f"    {b}", flush=True)
        if len(bad) > 12: print(f"    … {len(bad) - 12} more", flush=True)
    else:
        print(f"{name} PASS", flush=True)

def u32(k, off): return struct.unpack("<I", k.read(off, 4))[0]
def u16(k, off): return struct.unpack("<H", k.read(off, 2))[0]
def sha256(b): return hashlib.sha256(b).digest()

def box(k, v):
    """runtime_box_i32's bytes (runtime.vs runtime_box_i32): a class-3 block, the INT32 type-CID, the payload at +16"""
    b = k.f("alloc_block", 3); assert b > 0, b
    k.f("eve_int32_cid", b); k.st(b + 16, v); return b

def inb(k, off, n=L.EXTCID_OWN + 1):
    """the n bytes at off lie in the slab past its header: a reader never follows an address it has not bounded (a
    wrong layout fails a row; it never faults the harness)"""
    return AL["HEADER_SIZE"] <= off and off + n <= k.mem.data_len()

def page_of(off):
    return AL["HEADER_SIZE"] + ((off - AL["HEADER_SIZE"]) // AL["REGION_SIZE"]) * AL["REGION_SIZE"]

def asize(k, off):
    """the block's class size, from its bitmap page's header (PHV2_BLOCK_SIZE), as list.vs list_block_byte_size reads it"""
    return u32(k, page_of(off) + AL["PHV2_BLOCK_SIZE"])

def slot_vs_block(k, s_off, child, where):
    """§2.1's slot column for the slot at s_off naming the v3-headed block `child`"""
    s = k.core(s_off)
    if not inb(k, child): return [f"{where}: inner {child} is no slab block"]
    h = k.own(child)
    bad = [f"{where}: {m}" for m in L.slot_ok(s, h, child)]
    bad += [f"{where} child {child}: {m}" for m in L.core_ok(h, child)]
    if not any(s["sha"]): bad.append(f"{where}: slot SHA zero (an eager build seals every child)")
    return bad

def slot_vs_list_node(k, s_off, child, where):
    """slot_vs_block for a slot naming a LIST node (the root's head, a node's next): §2.3 has the slot's seal-equality
    bits "computed as MD-1 computes them", and MD-1's tier 1 (eve.vs _seq_tier1_bits, unchanged since the base) gives a
    slot naming a list root or node the node's own bits plus IDENT — so exactly that, not the bare header's bits"""
    seq = f"{where}: slot seq bits != child's"
    bad = [m for m in slot_vs_block(k, s_off, child, where) if m != seq]
    if inb(k, child):
        got = k.core(s_off)["flags"] & L.EXTCID_F_SEQ_ALL
        want = (k.own(child)["flags"] & L.EXTCID_F_SEQ_ALL) | L.EXTCID_F_IDENT
        if got != want: bad.append(f"{where}: slot seq bits {got:#x}, not the node's own | IDENT {want:#x} (MD-1 tier 1)")
    return bad

def slot_vs_value(k, s_off, child, where):
    """§2.1's slot column for the slot at s_off naming a value block (no own header — A0's Q1 ruling): the address, the
    version, the reserved bytes, the FLAGS, a live block of the element's kind, a SHA present"""
    s = k.core(s_off); bad = []
    if s["inner"] != child: bad.append(f"{where}: inner {s['inner']} != {child}")
    if not inb(k, child, 16): return bad + [f"{where}: {child} is no slab block"]
    if s["version"] != L.EXTCID_VERSION: bad.append(f"{where}: version {s['version']}")
    if s["rsv23"] or any(s["rsv28"]): bad.append(f"{where}: reserved bytes nonzero")
    if not s["flags"] & L.EXTCID_F_ACTIVE: bad.append(f"{where}: not ACTIVE")
    if s["flags"] & ~L.EXTCID_F_SLOT & 0xFFFFFFFF: bad.append(f"{where}: flags {s['flags']:#x}")
    if not any(s["sha"]): bad.append(f"{where}: SHA zero")
    if k.f("alloc_kstat_block_free", child) != 0: bad.append(f"{where}: element block {child} is not live")
    return bad

def build_map(k, n):
    m = k.f("hm_create"); assert m > 0, m
    for i in range(n):
        m = k.f("hm_assoc_off", m, box(k, i), box(k, i * 10)); assert m > 0, (i, m)
    return m

def walk(k, node, bad, path="root"):
    """every slot and inline value of the HAMT under `node`: answers the entries met"""
    if not inb(k, node):
        bad.append(f"{path}: {node} is no slab block"); return 0
    tag = k.tag(node)
    if tag == T_COLL:
        return k.read(node + H["HAMTK_COLL_COUNT_OFF"], 1)[0]
    if tag != T_BITMAP:
        bad.append(f"{path}: tag {tag:#x} is no HAMT node"); return 0
    bad += [f"{path} node {node}: {m}" for m in L.core_ok(k.own(node), node)]
    bad += [f"{path} node {node}: {m}" for m in L.ext_ok(k.own(node))]
    dbm, nbm = u32(k, node + H["NODE_DATA_BM_OFF"]), u32(k, node + H["NODE_NODE_BM_OFF"])
    kvt = u16(k, node + H["NODE_KVTOTAL_OFF"])
    cc, dc = bin(nbm).count("1"), bin(dbm).count("1")
    met = 0
    for i in range(cc):
        s = k.slot_at(node, H["NODE_CHILDREN_OFF"], i)
        child = k.core(s)["inner"]
        sb = slot_vs_block(k, s, child, f"{path}.c{i}")
        bad += sb
        if not sb: met += walk(k, child, bad, f"{path}.c{i}")
    # the inline entries follow the cc slots (at +64 apiece) and the dc 16-B key hashes
    p = node + H["NODE_CHILDREN_OFF"] + cc * L.EXTCID_CORE + dc * H["HASH_SIZE"]
    end = p + kvt
    for j in range(dc):
        if not (inb(k, p, 4) and p < end):
            bad.append(f"{path}.kv{j}: the entry at +{p - node} is past the node"); return met
        klen = u32(k, p)
        if klen > kvt or not inb(k, p + 4 + klen, 4):
            bad.append(f"{path}.kv{j}: klen {klen}"); return met
        vlen = u32(k, p + 4 + klen); v = p + 8 + klen
        if vlen > kvt: bad.append(f"{path}.kv{j}: vlen {vlen}"); return met
        if vlen != L.EXTCID_CORE: bad.append(f"{path}.kv{j}: vlen {vlen} != EXTCID_CORE")
        else: bad += slot_vs_value(k, v, k.core(v)["inner"], f"{path}.kv{j}")
        p = v + vlen; met += 1
    if p != end: bad.append(f"{path}: the kv region ends at +{p - node}, kv_total says +{end - node}")
    return met

# ── the rows ─────────────────────────────────────────────────────────────────────────────────────────────────────────
def r_node(k):
    bad = []
    m = build_map(k, 33)
    root_node = k.core(m + H["ROOT_CHILD_OFF"])["inner"]
    bad += slot_vs_block(k, m + H["ROOT_CHILD_OFF"], root_node, "root child slot")
    met = walk(k, root_node, bad)
    if met != 33: bad.append(f"the walk met {met} entries, not 33")
    for i in range(33):
        v = k.f("hm_get_off", m, box(k, i))
        if v <= 0 or k.ld(v + 16) != i * 10: bad.append(f"hm_get_off key {i} -> {v}")
    big = build_map(k, 2000)
    n = k.core(big + H["ROOT_CHILD_OFF"])["inner"]
    if not inb(k, n): return bad + [f"the 2,000-key map's root slot names {n}"]
    nbm, dbm = u32(k, n + H["NODE_NODE_BM_OFF"]), u32(k, n + H["NODE_DATA_BM_OFF"])
    want = H["NODE_CHILDREN_OFF"] + 32 * L.EXTCID_CORE              # 2,317 B
    if bin(nbm).count("1") != 32 or dbm: bad.append(f"2,000-key root node: node_bm {nbm:#x} data_bm {dbm:#x}")
    cls = k.f("size_to_class", want); cls_size = k.f("class_to_block_size", cls)
    if want != 2317 or cls != 12 or cls_size != 3200:
        bad.append(f"a 32-child node: {want} B → class {cls} ({cls_size} B), the layout comment says 2,317 B → class 12, 3,200 B")
    if asize(k, n) != cls_size: bad.append(f"the 32-child node's block is {asize(k, n)} B, not {cls_size}")
    return bad

def r_root(k):
    bad = []
    m = build_map(k, 33)
    if H["ROOT_BLOCK_SIZE"] != H["ROOT_CHILD_OFF"] + L.EXTCID_CORE or H["ROOT_FLAGS_OFF"] != H["ROOT_BLOCK_SIZE"] \
       or H["ROOT_PAYLOAD_SIZE"] != 4 + L.EXTCID_CORE or H["ROOT_META_OFF"] != 332 or H["ROOT_FLAGS_OFF"] != 325:
        bad.append(f"hamt.vs root names: {dict((x, H[x]) for x in ('ROOT_CHILD_OFF', 'ROOT_PAYLOAD_SIZE', 'ROOT_BLOCK_SIZE', 'ROOT_FLAGS_OFF', 'ROOT_META_OFF'))}")
    h = k.own(m)
    bad += [f"root: {x}" for x in L.core_ok(h, m) + L.ext_ok(h)]
    node = k.core(m + H["ROOT_CHILD_OFF"])["inner"]
    bad += slot_vs_block(k, m + H["ROOT_CHILD_OFF"], node, "root child slot 261..324")
    if not inb(k, node): return bad
    if k.read(m + H["ROOT_FLAGS_OFF"], 1)[0] != 0: bad.append("the flag byte @325 is not 0 on a fresh root")
    if k.ld(m + H["ROOT_META_OFF"]) != 0: bad.append("the metadata word @332 is not 0 on a fresh root")
    img = bytes([T_MAP]) + struct.pack("<i", 33) + k.sha(node)
    if k.sha(m) != sha256(img): bad.append("the root's SHA is not SHA-256([T_MAP][count][the child's SHA]) (§2.6)")
    sha0, slot0 = k.sha(m), k.read(m + H["ROOT_CHILD_OFF"], L.EXTCID_CORE)
    k.f("hm_set_flag", m, 1)
    if k.read(m + H["ROOT_FLAGS_OFF"], 1)[0] & 1 != 1: bad.append("hm_set_flag did not write the byte @ROOT_FLAGS_OFF")
    if k.sha(m) != sha0: bad.append("hm_set_flag changed the root's SHA (the flag byte is outside the seal)")
    if k.read(m + H["ROOT_CHILD_OFF"], L.EXTCID_CORE) != slot0: bad.append("hm_set_flag touched the root slot")
    return bad

def r_list(k):
    bad = []
    if k.has("list_conj"): bad.append("the kernel still exports list_conj (the inline-copy writer)")
    if LS["LNODE_HEADER_SIZE"] != LS["LNODE_NEXT_OFF"] + L.EXTCID_CORE or LS["LIST_ROOT_PAYLOAD"] != 4 + L.EXTCID_CORE:
        bad.append(f"list.vs names: LNODE_HEADER_SIZE {LS['LNODE_HEADER_SIZE']}, LIST_ROOT_PAYLOAD {LS['LIST_ROOT_PAYLOAD']}")
    m = build_map(k, 3)
    b1, b2, b1b = box(k, 1), box(k, 2), box(k, 1)
    elems = [b1, b2, b1b, m]                      # (list 1 2 1 m): conj'd from the tail
    l = k.f("list_create"); assert l > 0, l
    for e in reversed(elems):
        l = k.f("list_conj_off", l, e); assert l > 0, l
    bad += [f"list root: {x}" for x in L.core_ok(k.own(l), l) + L.ext_ok(k.own(l))]
    if k.ld(l + LS["LIST_COUNT_OFF"]) != 4: bad.append(f"count {k.ld(l + LS['LIST_COUNT_OFF'])}")
    node = k.core(l + LS["LIST_HEAD_OFF"])["inner"]
    bad += slot_vs_list_node(k, l + LS["LIST_HEAD_OFF"], node, "head slot")
    if not inb(k, node): return bad
    if k.sha(l) != sha256(bytes([T_LIST]) + struct.pack("<i", 4) + k.sha(node)):
        bad.append("the list root's SHA is not SHA-256([T_LIST][count][the head's SHA]) (§2.6)")
    if k.f("list_first_off", l) != b1: bad.append("list_first_off does not answer the first element's own block")
    shas = []
    for i, e in enumerate(elems):
        where = f"node {i}"
        bad += [f"{where}: {x}" for x in L.core_ok(k.own(node), node)]
        if k.ld(node + LS["LNODE_VLEN_OFF"]) != L.EXTCID_CORE: bad.append(f"{where}: vlen {k.ld(node + LS['LNODE_VLEN_OFF'])}")
        reg = node + LS["LNODE_HEADER_SIZE"]
        c = k.core(reg)
        if c["version"] != L.EXTCID_VERSION: bad.append(f"{where}: the value region's +22 is {c['version']}, not VERSION 3")
        if c["inner"] != e: bad.append(f"{where}: the value region's INNER_OFFSET {c['inner']} is not the element {e}")
        if e == m:
            bad += slot_vs_block(k, reg, m, f"{where} value")
            if c["sha"] != k.sha(m): bad.append(f"{where}: the value's SHA is not the map's own SHA")
        else:
            bad += slot_vs_value(k, reg, e, f"{where} value")
            if k.read(e, 16) != k.read(b1, 16): bad.append(f"{where}: the element is not a box_i32 block (type-CID @0..15)")
        shas.append(c["sha"])
        nxt = node + LS["LNODE_NEXT_OFF"]
        if i + 1 < len(elems):
            nn = k.core(nxt)["inner"]
            bad += slot_vs_list_node(k, nxt, nn, f"{where} next slot 261..324")
            if not inb(k, nn): return bad
            node = nn
        elif any(k.read(nxt, L.EXTCID_CORE)):
            bad.append(f"{where}: the tail's next slot is not all zero")
    if shas[0] != shas[2]: bad.append("two boxes of 1 image apart (the slot SHA is the content image)")
    if shas[0] == shas[1]: bad.append("the boxes of 1 and 2 image alike")
    return bad

def r_atom(k):
    bad = []
    if AT["ATOM_AUX0_OFF"] != AT["ATOM_EXTCID_OFF"] + L.EXTCID_CORE or AT["ATOM_AUX1_OFF"] != AT["ATOM_AUX0_OFF"] + 4:
        bad.append(f"atom.vs names: {dict((x, AT[x]) for x in ('ATOM_EXTCID_OFF', 'ATOM_AUX0_OFF', 'ATOM_AUX1_OFF'))}")
    v1, v2 = build_map(k, 2), build_map(k, 3)
    s1, s2, out = (k.f("alloc_block", k.f("size_to_class", L.EXTCID_CORE)) for _ in range(3))
    k.f("slot_store_root", s1, v1); k.f("slot_store_root", s2, v2)
    bad += slot_vs_block(k, s1, v1, "the minted slot")
    a = k.f("atom_alloc", s1); assert a > 0, a
    cls_size = k.f("class_to_block_size", AT["ATOM_CLASS_IDX"])
    if asize(k, a) != cls_size or cls_size < AT["ATOM_BLOCK_SIZE"]:
        bad.append(f"the atom block is {asize(k, a)} B; ATOM_CLASS_IDX's class is {cls_size} B, ATOM_BLOCK_SIZE {AT['ATOM_BLOCK_SIZE']}")
    if k.read(a + AT["ATOM_EXTCID_OFF"], L.EXTCID_CORE) != k.read(s1, L.EXTCID_CORE): bad.append("atom_alloc did not copy the 64-B slot")
    fence = b"\xa5" * (cls_size - AT["ATOM_AUX0_OFF"])
    k.write(a + AT["ATOM_AUX0_OFF"], fence)
    if k.f("atom_deref", a, out) != 1 or k.read(out, L.EXTCID_CORE) != k.read(s1, L.EXTCID_CORE): bad.append("atom_deref")
    if k.f("atom_cas", a, s2, s1) != 0: bad.append("atom_cas on a stale expected slot committed")
    if k.f("atom_cas", a, s1, s2) != 1: bad.append("atom_cas on the current slot lost")
    if k.read(a + AT["ATOM_EXTCID_OFF"], L.EXTCID_CORE) != k.read(s2, L.EXTCID_CORE): bad.append("the CAS did not install the new slot")
    if k.read(a + AT["ATOM_AUX0_OFF"], len(fence)) != fence: bad.append("the CAS wrote past the 64-B slot (aux words / slack)")
    return bad

def r_lazy(k):
    bad = []
    d = k.f("lazy_chunk_data_create"); assert d > 0, d
    want = LZ["LAZY_CHUNK_DATA_OFF"] + LZ["LAZY_CHUNK_WIDTH"] * L.EXTCID_CORE
    cls_size = k.f("class_to_block_size", LZ["LAZY_CHUNK_DATA_CLASS"])
    if asize(k, d) != cls_size or cls_size < want or k.f("size_to_class", want) != LZ["LAZY_CHUNK_DATA_CLASS"]:
        bad.append(f"chunk-data block {asize(k, d)} B; class {LZ['LAZY_CHUNK_DATA_CLASS']} is {cls_size} B; it holds {want} B")
    for i in range(LZ["LAZY_CHUNK_WIDTH"]):
        s = d + LZ["LAZY_CHUNK_DATA_OFF"] + i * L.EXTCID_CORE
        if i + 1 < LZ["LAZY_CHUNK_WIDTH"]: k.write(s + L.EXTCID_CORE, b"\xa5" * L.EXTCID_CORE)
        b = box(k, i)
        if k.f("lazy_chunk_data_set", d, i, b) != 0: bad.append(f"lazy_chunk_data_set {i}")
        bad += slot_vs_value(k, s, b, f"chunk slot {i}")
        if i + 1 < LZ["LAZY_CHUNK_WIDTH"] and k.read(s + L.EXTCID_CORE, L.EXTCID_CORE) != b"\xa5" * L.EXTCID_CORE:
            bad.append(f"chunk slot {i}'s write reached slot {i + 1}")
    return bad

def r_struct(k):
    bad = []
    keys = [b"a", b"b"]; sig = b"a:1|b:1"
    kb = k.f("alloc_block", 4); sg = k.f("alloc_block", 4); ko = k.f("alloc_block", 4); to = k.f("alloc_block", 3)
    k.write(kb, b"".join(keys)); k.write(sg, sig)
    k.write(ko, struct.pack("<iiii", kb, 1, kb + 1, 1)); k.write(to, struct.pack("<ii", SS["SS_T_INT32"], SS["SS_T_INT32"]))
    shape = k.f("shape_register", sg, len(sig), 2, ko, to); assert shape > 0, shape
    stride = k.f("shape_stride", shape)
    if stride != 16: bad.append(f"the a:int b:int shape's stride is {stride}, not 16")
    s = k.f("struct_alloc", shape); assert s > 0, s
    k.f("struct_put", s, 0, 11); k.f("struct_put", s, 1, 22)
    src = k.f("alloc_block", 3); k.st(src, 33)
    mem_end = k.mem.data_len()
    before = ctypes.string_at(k.base(), mem_end)
    blk = k.f("struct_set", s, 1, src); assert blk > 0, blk
    after = ctypes.string_at(k.base(), mem_end)
    pg = page_of(blk); data_off = u32(k, pg + AL["PHV2_DATA_OFF"])
    allowed = [(0, AL["HEADER_SIZE"]), (pg, pg + data_off), (blk, blk + asize(k, blk))]
    CH = 1 << 16; stray = []
    for c0 in range(0, mem_end, CH):
        if before[c0:c0 + CH] == after[c0:c0 + CH]: continue
        for i in range(c0, min(c0 + CH, mem_end)):
            if before[i] != after[i] and not any(a0 <= i < a1 for a0, a1 in allowed): stray.append(i)
    if stray:
        bad.append(f"struct_set wrote {len(stray)} byte(s) outside its block {blk} (+{asize(k, blk)} B): first at "
                   f"{stray[0]} (blk+{stray[0] - blk}), last at {stray[-1]} (blk+{stray[-1] - blk})")
    if k.f("struct_get", blk, 0) != 11 or k.f("struct_get", blk, 1) != 33: bad.append("struct_set's copy lost a field")
    if k.f("struct_get", s, 1) != 22: bad.append("struct_set changed its source")
    return bad

def live_bytes(k):
    """the allocator's census (alloc.vs alloc_census: used blocks x class size over every class), as kernel_v3_vec.py reads it"""
    out = k.f("alloc_block", 4); total = 0
    for c in range(15):   # classes 0..14 (alloc.vs size_to_class), as kernel_v3_vec.py
        k.f("alloc_census", c, out); total += u32(k, out + 8) * k.f("class_to_block_size", c)
    k.f("free_block_off", out)
    return total

def reach_bytes(k, node, seen):
    """the bytes of every HAMT node under `node` (bitmap nodes and collision buckets), each counted once"""
    if node in seen or not inb(k, node): return 0
    seen.add(node); total = asize(k, node)
    if k.tag(node) != T_BITMAP: return total
    nbm = u32(k, node + H["NODE_NODE_BM_OFF"])
    for i in range(bin(nbm).count("1")):
        total += reach_bytes(k, k.core(k.slot_at(node, H["NODE_CHILDREN_OFF"], i))["inner"], seen)
    return total

def r_transient(k):
    """TRANSIENT (2026-10-25, the transient-map remainder of ExtCID v3 Phase C — C1's R-C1.1 measured a 100k-key transient
    build leaving 153,966,464 B of dead nodes beside the map's 30,713,536 B): hamt.vs node_assoc_mut frees the OWNED node it
    supersedes at the write, so after hm_persistent the slab holds no dead node — the live bytes the build added are the
    map's reachable nodes and its two roots, within a page of slack; the map's count is n and every key reads back"""
    bad = []; n = 3000; eid = 7
    boxes = [(box(k, i), box(k, i * 10)) for i in range(n)]   # minted before the census: not the build's bytes
    before = live_bytes(k)
    m0 = k.f("hm_create"); t = k.f("hm_transient", m0)
    if m0 <= 0 or t <= 0: return [f"hm_create {m0} / hm_transient {t}"]
    for i, (kb, vb) in enumerate(boxes):
        r = k.f("hm_assoc_mut_off", t, kb, vb, eid)
        if r <= 0: return [f"hm_assoc_mut_off {r} at {i}"]
    m = k.f("hm_persistent", t, eid)
    added = live_bytes(k) - before
    reach = reach_bytes(k, k.core(m + H["ROOT_CHILD_OFF"])["inner"], set()) + asize(k, m0) + asize(k, t)
    slack = 4096
    print(f"TRANSIENT {n}-key transient build: {added} B added, {reach} B reachable (nodes + roots); dead {added - reach} B", flush=True)
    if added > reach + slack: bad.append(f"{added - reach} B of dead nodes left by the build (allowed {slack})")
    if added < reach - slack: bad.append(f"added {added} B < reachable {reach} B: the census misses the build")
    if u32(k, m + H["ROOT_COUNT_OFF"]) != n: bad.append(f"count {u32(k, m + H['ROOT_COUNT_OFF'])} != {n}")
    for i in (0, 1, n // 2, n - 1):
        v = k.f("hm_get_off", m, boxes[i][0])
        if v <= 0 or u32(k, v + 16) != i * 10: bad.append(f"key {i} reads {v}")
    return bad

ROWS = {"NODE": r_node, "ROOT": r_root, "LIST": r_list, "ATOM": r_atom, "LAZY": r_lazy, "STRUCT": r_struct, "TRANSIENT": r_transient}

def main(argv):
    names = [a.upper() for a in argv] or list(ROWS)
    for n in names:
        if n not in ROWS: print(f"unknown row {n}; rows: {' '.join(ROWS)}"); return 2
    print(f"kernel {os.path.relpath(L.KERNEL_WASM, L.REPO)}", flush=True)
    for n in names:
        k = L.fresh()
        try: row(n, ROWS[n](k))
        except Exception as e: row(n, [f"raised {type(e).__name__}: {e}"])
    print("ALL PASS" if ok_all else "SOME FAIL", flush=True)
    return 0 if ok_all else 1

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
