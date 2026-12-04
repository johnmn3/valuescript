#!/usr/bin/env python3
"""ExtCID v3 the kernel-direct rows: the slot store, the
seal image, the attested digest, the vector's tail record, resolution by content and by page, `=`. Tooling, not product
code: python3 -I, the `wasmtime` package, the kernel through A5's loader vs/test/core-census/v3_layout.py (every ExtCID
width, offset and flag is extcid.vs's, read there; every body position is its owner's global, read here from the
kernel sources by name — nothing is restated as a number).

  SLOT          slot_store / slot_store_root over a slot area filled with 0xA5: bytes 0..63 are §2.1's slot (the page-CID
                of the child's region, INNER_OFFSET, VERSION 3, reserved bytes zero, FLAGS = ACTIVE | the child's
                seal-equality bits, the child's 32-byte image) for a map, a vector, an INT32 box (the tier-2 image) and a
                handle (the opaque image, no page-CID); bytes 64.. untouched
  DEFER         under eve_defer_seal_set: the SHA zero, FLAGS ACTIVE alone (bits 0), the head written; slot_store_root
                never defers
  IMAGE         SHA-256 over [tag][payload with each slot as its 32-byte SHA] recomputed in Python equals the block's
                own SHA for every block of a 40-entry map, a 40-element vector and a map built under the defer flag (its
                deferred slots imaged from their children, as the seal folds them)
  ATTEST-IMAGE  a band written into own bytes 64..191 by raw memory, FLAGS.EXT | ATTESTED set, seal_block: the SHA is
                SHA-256(image ‖ band); FLAGS but the seal-equality bits and bytes 64..255 unchanged
  VEC-OWN       after 40 appends every vector block's own bytes 64..255 are zero; each node's record past its last slot
                (r = node + VEC_NODE_CHILDREN_OFF + cap × EXTCID_CORE) covers an even n of its occupied slots, is tagged
                with the node's digest, and holds the SHA-256 chaining value and the 9 pending bytes of its image prefix
  RESOLVE       a world's pages adopted into a second world (eve_page_adopt_b64) resolve through their page-CIDs (a
                300-entry map and a 70-element vector read back, the root's SHA the first world's); wire images adopted
                children first (eve_block_adopt) resolve by content (a reference by content → the adopted block)
  EQ            eve_seal_eq / eve_val_eq: equal maps built two ways 1; maps one value apart 0; two records equal in their
                entries (a double among them) attested in epochs 3 and 4: eve_seal_eq 0 under neg 0 and 1, eve_val_eq 0;
                a record with itself 1; a kernel keyword's content image (ALIAS) and two kernel-built [:a] vectors
                seal equal and are = (A0 ruling (2))
  ALIGN         the page layout (alloc.vs page header; A0's defect of 2026-10-24: 28-B descriptor rows over an odd block
                count left every block of a page at 4 mod 8): on a fresh kernel (no allocator id: 1 MB pages, no queue)
                and on an owned instance (id 1), for every class 0..14: alloc_block from the first block until one lies
                past the first page, then alloc_page_for_thread at 65536 / 262144 / 1048576 (an id-less mint is 1 MB) —
                every block at its class's natural alignment, min(16, block size), first and last of every page; every
                page's DATA_OFF 16-aligned, its descriptor table (DATA_OFF − TOTAL_BLKS × DESC_SIZE) past its bitmap, its
                blocks inside the page, the queue of every page minted with one (RQ_OFF set) valid (alloc_page_info's
                capacity = TOTAL_BLKS: page_has_queue agrees with the stored offsets)
  STATIC        a block on no allocator page (A0's unit of 2026-10-24: a program's static constant — a string literal's
                block, which a v3 slot names where v2 embedded the value — in a region whose base carries no PAGE_MAGIC;
                A4's sbprobe element 2 trapped `integer divide by zero` in alloc_kstat_block_free, and free_block_off
                of it trapped the same way): on a fresh kernel and an owned instance, alloc_kstat_block_free answers -1,
                free_block_off and alloc_kstat_free_as answer 0, the region is byte-identical; a page block beside it
                answers live 0, freed 1, free 1; the query answers -1 below the header, past the memory and inside a
                page's own header. The page queries (A0's arbitration, 7:52 AM ET): for the same block and edges
                rt_kstat_page_owner -1, alloc_page_info's 11 fields 0 (page 0: no allocator page; nothing past the 44-byte
                row written), alloc_page_label -1, the region byte-identical; for a page block, alloc_page_info names its
                page and its owner field, rt_kstat_page_owner and alloc_page_label read that page's header words
  SLAB-FULL     the program runtime's alloc_sized on a full slab (ExtCID v3 C4, R-C4.2; B's remainder 6) — kernel.wasm +
                runtime.wasm + the program-runtime module through vs/wasm-threads/tests/kernel_direct_pin_retire_threads.py's
                World (its fd_write captured), driven by prog:vs.core/rt-strleaf (leaf_big: alloc_sized of n + 24 B): a
                3-region run below the ceiling answers a STRING_LEAF block of that length, the counter +3; a run sized from
                the region counter to end one slot past LAST_SOUND_REGION_SLOT — its first claim sound, its last refused by
                claim_region at the ceiling inside the multi-region loop — writes oom_blk's line to stderr (the site label
                read from oom_blk's own code in program_runtime.vs) and then traps, never a bare `unreachable`; and a run
                whose first claim is refused writes the same line (the control: the arm that already named it)
  KEY-FREE      the rows leg:r.g / leg:r.cp free the key they are handed (ExtCID v3 C4; C1's R-C1.6 verdict, A's R8),
                the same World: a map {"present-key" 1}; each call handed a fresh mint of leg:k.tks, as the emitter's
                inline get / contains? arm mints one per call (backend.vs hash-map-get-arm: a present get r.cp then r.g,
                two mints): the allocator's class-4 census (alloc_census used) after 2,000 absent gets, 2,000 present gets
                and 2,000 absent contains? is what it was before them (C1 measured +2000 / +4000 before the fix), every
                answer right (absent nil, present the stored 1, contains? false / true)

usage: python3 -I kernel_v3_slot.py [<kernel.wasm>] [--runtime <runtime.wasm>] [--pr <program-runtime.wasm>] [--only F,…]
       (kernel default: v3_layout.py's, or $V3_KERNEL; runtime default: the tree's runtime.wasm; program runtime default:
       the tree's program-runtime.wat assembled here by wat2wasm, the dsl-port-gate's flags; --only runs those families)
prints `<ROW> PASS` / `<ROW> FAIL` per row family and exits 0 iff every row passes"""
import base64, ctypes, glob, hashlib, importlib.util, os, re, struct, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
KDIR = os.path.join(L.VS, "src", "vs", "kernel", "wasm")

# ── the owners' globals, by name, from the kernel sources (a body position belongs to its collection) ───────────────────
_G = {}
for _f in sorted(glob.glob(os.path.join(KDIR, "*.vs"))):
    for _ln in open(_f, encoding="utf-8"):
        _code = _ln.split(";;", 1)[0]
        for _n, _v in re.findall(r"\(wasm/global\s+([A-Z][A-Z0-9_]*)\s+(?::-\s+:i64\s+)?(-?\d+|0x[0-9a-fA-F]+)N?\s*\)", _code):
            _G.setdefault(_n, int(_v, 0))
def G(n): return _G[n]
def i64(n): return G(n) & 0xFFFFFFFFFFFFFFFF

TAG = L.EXTCID_OWN                      # the type tag sits at the body start (invariant C)
PAY = TAG + 1                           # the payload
SEQ = L.EXTCID_F_SEQ_ALL

FAILS = {}
def row(fam, label, ok, detail=""):
    FAILS.setdefault(fam, [])
    if not ok: FAILS[fam].append(label + (f" [{detail}]" if detail else ""))
    print(("ok   " if ok else "FAIL ") + fam + " " + label + (f"  [{detail}]" if detail and not ok else ""), flush=True)
    return ok

# ── kernel helpers ───────────────────────────────────────────────────────────────────────────────────────────────────
def u8(k, o): return k.read(o, 1)[0]
def u32(k, o): return int.from_bytes(k.read(o, 4), "little")
def region_base(o): return G("HEADER_SIZE") + ((o - G("HEADER_SIZE")) // G("REGION_SIZE")) * G("REGION_SIZE")
def page_cid(k, o): return k.read(region_base(o) + G("PHV2_PAGE_CID"), 16)
def asize(k, o): return u32(k, region_base(o) + G("PHV2_BLOCK_SIZE"))
def box(k, v):
    b = k.f("alloc_block", 3); assert b > 0, b
    k.f("eve_int32_cid", b); k.write(b + 16, struct.pack("<i", v)); return b
def dbl(k, d):
    b = k.f("alloc_block", 3); assert b > 0, b
    k.write(b, bytes([0xF6] * 8 + [0xF4] * 8) + struct.pack("<d", d) + bytes(8)); return b
def hmap(k, pairs):
    m = k.f("hm_create")
    for a, b in pairs: m = k.f("hm_assoc_off", m, a, b)
    return m
def vec(k, blocks):
    v = k.f("vec_create")
    for b in blocks: v = k.f("vec_conj_off", v, b)
    return v
def headed(k, c):
    return (c >= G("HEADER_SIZE") and u32(k, c + L.EXTCID_INNER_OFF) == c and u8(k, c + L.EXTCID_VERSION_OFF) == L.EXTCID_VERSION
            and u32(k, c + L.EXTCID_FLAGS_OFF) & L.EXTCID_F_ACTIVE)
INT32_CID = struct.pack("<QQ", i64("INT32_TYPE_CID_LO"), i64("INT32_TYPE_CID_HI"))
def child_image(k, c):
    """the 32-byte image _slot_image gives child c, for the kinds these rows build (a collection block, an INT32 box)"""
    if headed(k, c): return k.sha(c)
    if k.read(c, 16) == INT32_CID: return INT32_CID + k.read(c + 16, 4) + bytes(12)
    raise AssertionError(f"child_image: kind of {c} not modelled here")
def slot_image(k, s):
    sha = k.read(s + L.EXTCID_SHA_OFF, L.EXTCID_SHA_SIZE)
    inner = u32(k, s + L.EXTCID_INNER_OFF)
    if inner and not any(sha): return child_image(k, k.f("eve_slot_child", s))   # deferred: computed as the seal folds it
    return sha
def is_vec_root(k, b): return k.read(b, 8) == struct.pack("<Q", i64("VEC_ROOT_CID_LO"))
def vec_cap(k, n):
    a = asize(k, n)
    return 32 if a < G("VEC_NODE_CHILDREN_OFF") + L.EXTCID_CORE else min(32, (a - G("VEC_NODE_CHILDREN_OFF")) // L.EXTCID_CORE)
def vec_occupied(k, n):
    c = vec_cap(k, n)
    while c and not u8(k, n + G("VEC_NODE_CHILDREN_OFF") + (c - 1) * L.EXTCID_CORE + L.EXTCID_VERSION_OFF): c -= 1
    return c
def local_ref(k, v):
    return (u8(k, v + L.EXTCID_VERSION_OFF) == L.EXTCID_VERSION and
            (u32(k, v + L.EXTCID_FLAGS_OFF) & ~SEQ & 0xFFFFFFFF) == L.EXTCID_F_ACTIVE)

def image(k, b):
    """THE SEAL IMAGE of block b, built in Python from the layout (IMPL-PLAN.md §2.6), and the blocks its slots name"""
    tag = u8(k, b + TAG); out = bytearray([tag]); kids = []
    def raw(a, z): out.extend(k.read(a, z - a))
    def slot(s): out.extend(slot_image(k, s)); c = k.f("eve_slot_child", s); kids.append(c) if c > 0 else None
    if tag == G("T_MAP"):
        raw(b + PAY, b + G("ROOT_CHILD_OFF")); slot(b + G("ROOT_CHILD_OFF"))
        raw(b + G("ROOT_CHILD_OFF") + L.EXTCID_CORE, b + PAY + G("ROOT_PAYLOAD_SIZE"))
    elif tag == G("T_VEC") and is_vec_root(k, b):
        raw(b + PAY, b + G("VEC_TAIL_OFF")); slot(b + G("VEC_TAIL_OFF")); slot(b + G("VEC_TRIE_OFF"))
        raw(b + G("VEC_TRIE_OFF") + L.EXTCID_CORE, b + PAY + G("VEC_ROOT_PAYLOAD"))
    elif tag == G("T_VEC"):
        raw(b + PAY, b + G("VEC_NODE_CHILDREN_OFF"))
        for i in range(vec_occupied(k, b)): slot(b + G("VEC_NODE_CHILDREN_OFF") + i * L.EXTCID_CORE)
    elif tag == G("T_HAMT_NODE_BITMAP"):
        cc = bin(u32(k, b + G("NODE_NODE_BM_OFF"))).count("1"); dc = bin(u32(k, b + G("NODE_DATA_BM_OFF"))).count("1")
        kvt = u32(k, b + G("NODE_KVTOTAL_OFF")) & 0xFFFF
        raw(b + PAY, b + G("NODE_CHILDREN_OFF"))
        for i in range(cc): slot(b + G("NODE_CHILDREN_OFF") + i * L.EXTCID_CORE)
        p = b + G("NODE_CHILDREN_OFF") + cc * L.EXTCID_CORE; raw(p, p + dc * 16); p += dc * 16; end = p + kvt
        for j in range(dc):
            kl = u32(k, p); vl = u32(k, p + 4 + kl); v = p + 8 + kl
            raw(p, v)
            if vl == L.EXTCID_CORE and cc + j < 32 and local_ref(k, v): slot(v)
            else: raw(v, v + vl)
            p = v + vl
        raw(p, end)
    else:
        raise AssertionError(f"image: tag {tag:#x} not modelled here")
    return bytes(out), kids

def blocks_of(k, root):
    seen, todo, out = set(), [root], []
    while todo:
        b = todo.pop()
        if b in seen or not headed(k, b): continue
        seen.add(b); out.append(b); todo.extend(image(k, b)[1])
    return out

# ── SHA-256 midstate (the vector record holds one) ───────────────────────────────────────────────────────────────────
_K = [0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01,
      0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
      0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
      0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08,
      0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
      0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]
_H0 = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
def _ror(x, n): return ((x >> n) | (x << (32 - n))) & 0xFFFFFFFF
def midstate(data):
    """SHA-256's chaining value after the whole 64-byte blocks of data, and the pending tail"""
    h = list(_H0); n = len(data) // 64
    for i in range(n):
        w = list(struct.unpack(">16I", data[64 * i:64 * i + 64]))
        for t in range(16, 64):
            s0 = _ror(w[t - 15], 7) ^ _ror(w[t - 15], 18) ^ (w[t - 15] >> 3)
            s1 = _ror(w[t - 2], 17) ^ _ror(w[t - 2], 19) ^ (w[t - 2] >> 10)
            w.append((w[t - 16] + s0 + w[t - 7] + s1) & 0xFFFFFFFF)
        a, b, c, d, e, f, g, hh = h
        for t in range(64):
            t1 = (hh + (_ror(e, 6) ^ _ror(e, 11) ^ _ror(e, 25)) + ((e & f) ^ (~e & g)) + _K[t] + w[t]) & 0xFFFFFFFF
            t2 = ((_ror(a, 2) ^ _ror(a, 13) ^ _ror(a, 22)) + ((a & b) ^ (a & c) ^ (b & c))) & 0xFFFFFFFF
            hh, g, f, e, d, c, b, a = g, f, e, (d + t1) & 0xFFFFFFFF, c, b, a, (t1 + t2) & 0xFFFFFFFF
        h = [(x + y) & 0xFFFFFFFF for x, y in zip(h, (a, b, c, d, e, f, g, hh))]
    return struct.pack("<8I", *h), data[64 * n:]    # the kernel keeps H as eight little-endian words (sha256.vs)

# ── the rows ─────────────────────────────────────────────────────────────────────────────────────────────────────────
def slot_rows(k):
    fam = "SLOT"
    m = hmap(k, [(box(k, i), box(k, 10 * i)) for i in range(5)]); v = vec(k, [box(k, i) for i in range(3)]); x = box(k, 7)
    for store in ("slot_store", "slot_store_root"):
        # a slot's seal-equality bits are the child's, and a vector root adds XREP (eve.vs _seq_tier1_bits)
        for label, child, extra in (("a map", m, 0), ("a vector", v, L.EXTCID_F_XREP)):
            s = k.f("alloc_block", 5); k.write(s, b"\xA5" * 128); k.f(store, s, child)
            c = L.core(k.read(s, L.EXTCID_CORE)); bad = []
            if c["inner"] != child or k.read(s + L.EXTCID_INNER_OFF + 4, 2) != bytes(2): bad.append(f"inner {c['inner']}")
            if c["version"] != L.EXTCID_VERSION or c["rsv23"] or any(c["rsv28"]): bad.append("version / reserved bytes")
            if c["flags"] != L.EXTCID_F_ACTIVE | (k.flags(child) & SEQ) | extra: bad.append(f"flags {c['flags']:#x}")
            if c["page_cid"] != page_cid(k, child): bad.append("page-CID != the child's region's")
            if c["sha"] != k.sha(child): bad.append("sha != the child's")
            if k.read(s + L.EXTCID_CORE, 128 - L.EXTCID_CORE) != b"\xA5" * (128 - L.EXTCID_CORE): bad.append("bytes past +63 written")
            row(fam, f"{store}: {label} child — bytes 0..63 are §2.1's slot, 64.. untouched", not bad, "; ".join(bad))
    s = k.f("alloc_block", 5); k.write(s, b"\xA5" * 128); k.f("slot_store", s, x); c = L.core(k.read(s, L.EXTCID_CORE))
    ok = (c["inner"] == x and c["version"] == L.EXTCID_VERSION and c["flags"] == L.EXTCID_F_ACTIVE and c["rsv23"] == 0
          and not any(c["rsv28"]) and c["sha"] == INT32_CID + struct.pack("<i", 7) + bytes(12) and c["page_cid"] == page_cid(k, x)
          and k.read(s + L.EXTCID_CORE, 64) == b"\xA5" * 64)
    row(fam, "slot_store: an INT32 box child — the tier-2 image [CID][7][zeros], FLAGS ACTIVE (INT32 adds no bit)", ok, str(c))
    s = k.f("alloc_block", 5); k.write(s, b"\xA5" * 128); k.f("slot_store", s, -5); c = L.core(k.read(s, L.EXTCID_CORE))
    ok = (not any(c["page_cid"]) and k.read(s + L.EXTCID_INNER_OFF, L.EXTCID_INNER_SIZE) == struct.pack("<i", -5) + bytes(2)
          and c["sha"] == bytes(16) + struct.pack("<i", -5) + bytes(12) and c["flags"] == L.EXTCID_F_ACTIVE | L.EXTCID_F_IDENT
          and k.read(s + L.EXTCID_CORE, 64) == b"\xA5" * 64)
    row(fam, "slot_store: a handle (-5) — no page-CID, the opaque image, IDENT", ok, str(c))

def defer_rows(k):
    fam = "DEFER"
    m = hmap(k, [(box(k, i), box(k, i)) for i in range(5)])
    k.f("eve_defer_seal_set", 1)
    s = k.f("alloc_block", 5); k.write(s, b"\xA5" * 128); k.f("slot_store", s, m)
    r = k.f("alloc_block", 5); k.write(r, b"\xA5" * 128); k.f("slot_store_root", r, m)
    k.f("eve_defer_seal_set", 0)
    c = L.core(k.read(s, L.EXTCID_CORE))
    ok = (not any(c["sha"]) and c["flags"] == L.EXTCID_F_ACTIVE and c["inner"] == m and c["version"] == L.EXTCID_VERSION
          and c["page_cid"] == page_cid(k, m) and k.read(s + L.EXTCID_CORE, 64) == b"\xA5" * 64)
    row(fam, "slot_store under the defer flag: SHA zero, FLAGS ACTIVE alone, the head written, 64.. untouched", ok, str(c))
    c = L.core(k.read(r, L.EXTCID_CORE))
    row(fam, "slot_store_root under the defer flag: never deferred (the child's SHA)", c["sha"] == k.sha(m), str(c))

def image_rows(k):
    fam = "IMAGE"
    def check(label, root):
        bl = blocks_of(k, root); bad = [b for b in bl if hashlib.sha256(image(k, b)[0]).digest() != k.sha(b)]
        row(fam, f"{label}: SHA-256(image) = the own SHA for all {len(bl)} blocks", not bad and len(bl) > 1, f"{len(bad)} differ")
    check("a 40-entry map", hmap(k, [(box(k, i), box(k, 100 + i)) for i in range(40)]))
    check("a 40-element vector", vec(k, [box(k, i) for i in range(40)]))
    k.f("eve_defer_seal_set", 1)
    d = hmap(k, [(box(k, 1), vec(k, [box(k, 1), box(k, 2)])), (box(k, 2), box(k, 3))])
    k.f("eve_defer_seal_set", 0)
    row(fam, "the defer-flag map's root slot is deferred (its SHA zero)",
        not any(k.read(d + G("ROOT_CHILD_OFF") + L.EXTCID_SHA_OFF, L.EXTCID_SHA_SIZE)))
    check("a map built under the defer flag (deferred slots imaged from their children)", d)

def attest_rows(k):
    fam = "ATTEST-IMAGE"
    pairs = lambda: [(box(k, 1), box(k, 2)), (box(k, 3), dbl(k, 2.5))]
    m, plain = hmap(k, pairs()), hmap(k, pairs())
    band = os.urandom(L.EXTCID_ATTEST_SIZE)
    k.write(m + L.EXTCID_ATTEST_OFF, band)
    f0 = k.flags(m) | L.EXTCID_F_EXT | L.EXTCID_F_ATTESTED | L.EXTCID_F_HAS_EPOCH | L.EXTCID_F_HAS_SPEC_ID
    k.write(m + L.EXTCID_FLAGS_OFF, struct.pack("<I", f0)); ext0 = k.read(m + L.EXTCID_EXT_OFF, L.EXTCID_OWN - L.EXTCID_EXT_OFF)
    k.f("seal_block", m, G("ROOT_PAYLOAD_SIZE"))
    img = image(k, m)[0]
    row(fam, "SHA = SHA-256(image ‖ hdr[64..191])", k.sha(m) == hashlib.sha256(img + band).digest())
    row(fam, "an unattested twin seals SHA-256(image) — the same image, a different digest",
        k.sha(plain) == hashlib.sha256(image(k, plain)[0]).digest() and image(k, plain)[0] == img and k.sha(plain) != k.sha(m))
    row(fam, "FLAGS but the seal-equality bits unchanged; own bytes 64..255 unchanged",
        (k.flags(m) & ~SEQ) == (f0 & ~SEQ) and k.read(m + L.EXTCID_EXT_OFF, L.EXTCID_OWN - L.EXTCID_EXT_OFF) == ext0)
    return m

def vec_own_rows(k):
    fam = "VEC-OWN"
    v = vec(k, [box(k, i) for i in range(40)])
    bl = [b for b in blocks_of(k, v) if u8(k, b + TAG) == G("T_VEC")]
    zero = [b for b in bl if any(k.read(b + L.EXTCID_EXT_OFF, L.EXTCID_OWN - L.EXTCID_EXT_OFF))]
    row(fam, f"after 40 appends every vector block's own bytes 64..255 are zero ({len(bl)} blocks)", not zero and len(bl) >= 3)
    nodes = [b for b in bl if not is_vec_root(k, b)]; bad = []
    for n in nodes:
        occ = vec_occupied(k, n); r = n + G("VEC_NODE_CHILDREN_OFF") + vec_cap(k, n) * L.EXTCID_CORE
        cnt = struct.unpack("<i", k.read(r + 32, 4))[0]; tag = k.read(r + 36, 8)
        # the image prefix the record covers: the node's header bytes (tag .. its first slot) and n 32-byte images
        h, pend = midstate(image(k, n)[0][:G("VEC_NODE_CHILDREN_OFF") - TAG + L.EXTCID_SHA_SIZE * cnt]) if 0 <= cnt <= occ else (b"", b"")
        if r + 53 > n + asize(k, n): bad.append(f"{n}: record past the allocation")
        elif cnt % 2 or not (occ - 1 <= cnt <= occ): bad.append(f"{n}: n {cnt} of {occ}")
        elif tag != k.sha(n)[:8]: bad.append(f"{n}: tag")
        elif k.read(r, 32) != h or k.read(r + 44, 9) != pend: bad.append(f"{n}: state")
    row(fam, f"each of the {len(nodes)} nodes keeps its record past its last slot (even n, tagged, its midstate)", not bad and nodes, "; ".join(bad))

def resolve_rows(path):
    fam = "RESOLVE"
    a = L.world(path)
    v = vec(a, [box(a, 500 + i) for i in range(70)])
    first = a.f("alloc_block", 2)
    for _ in range(200000):                                   # the next block lands in a page of its own
        if region_base(a.f("alloc_block", 12)) != region_base(first): break
    m = a.f("hm_assoc_off", hmap(a, [(box(a, i), box(a, i)) for i in range(300)]), box(a, 99), v)
    sm = a.f("alloc_block", 5); a.f("slot_store_root", sm, m); slot_m = a.read(sm, L.EXTCID_CORE)
    pages = [(G("HEADER_SIZE") + r * G("REGION_SIZE")) for r in range(a.ld(0))]
    pages = [(p, a.read(p, G("REGION_SIZE"))) for p in pages if u32(a, p) == G("PAGE_MAGIC")]
    b = L.world(path)
    ok = True
    for _base, data in pages:
        txt = base64.b64encode(data); t0 = b.f("claim_region"); b.f("claim_region"); b.write(t0, txt)
        want = b.f("alloc_block", 2); b.write(want, data[G("PHV2_PAGE_CID"):G("PHV2_PAGE_CID") + 16])
        ok = ok and b.f("eve_page_adopt_b64", t0, len(txt), want) > 0
    s2 = b.f("alloc_block", 5); b.write(s2, slot_m)
    root = b.f("eve_slot_child", s2)
    # key 99's value is the vector (the hm_assoc_off above), read by its elements and its SHA; the other 299 keys hold
    # their own box
    good = sum(1 for i in range(300) if i != 99 and (lambda g: g > 0 and struct.unpack("<i", b.read(g + 16, 4))[0] == i)(b.f("hm_get_off", root, box(b, i))))
    got = b.f("hm_get_off", root, box(b, 99))
    vgood = sum(1 for i in range(70) if got > 0 and struct.unpack("<i", b.read(b.f("vec_nth_off", got, i) + 16, 4))[0] == 500 + i)
    row(fam, f"{len(pages)} pages adopted into a second world: the map resolves through its page-CIDs ({good}/299, key 99 the vector {vgood}/70 under the first world's SHA), the root's SHA the first world's",
        ok and good == 299 and vgood == 70 and got > 0 and b.sha(got) == a.sha(v) and b.sha(root) == a.sha(m), f"{good} {vgood}")
    # by content: wire images, children first, each under the key its parent's slot names
    c = L.world(path)
    t = hmap(a, [(box(a, 1), vec(a, [box(a, 1), box(a, 2), box(a, 3)]))])
    order, seen = [], set()
    def post(x):                                              # children before parents
        if x in seen or not headed(a, x): return
        seen.add(x)
        for y in image(a, x)[1]: post(y)
        order.append(x)
    post(t)
    adopted = {}
    for x in order:
        n = a.f("eve_block_image", x, 0, 0); buf = a.f("alloc_block", 14); a.f("eve_block_image", x, buf, n)
        img = a.read(buf, n); src = c.f("alloc_block", 14); c.write(src, img); key = c.f("alloc_block", 3); c.write(key, a.sha(x))
        adopted[x] = c.f("eve_block_adopt", src, n, key)
    croot = adopted[t]
    sl = croot + G("ROOT_CHILD_OFF"); cc = L.core(c.read(sl, L.EXTCID_CORE))
    row(fam, "wire images adopted by content: every block adopted, the root's slot a reference by content that resolves",
        all(r > 0 for r in adopted.values()) and not any(cc["page_cid"]) and cc["inner"] == 0 and c.f("eve_slot_resolve", sl) > 0
        and c.sha(croot) == a.sha(t), str(adopted))

def eq_rows(k):
    fam = "EQ"
    asc = hmap(k, [(box(k, i), box(k, i)) for i in range(300)]); desc = hmap(k, [(box(k, i), box(k, i)) for i in reversed(range(300))])
    oth = hmap(k, [(box(k, i), box(k, i if i != 7 else -7)) for i in range(300)])
    row(fam, "equal 300-maps built ascending / descending: eve_seal_eq 1 (neg 0 and 1), eve_val_eq 1",
        k.f("eve_seal_eq", asc, desc, 0) == 1 and k.f("eve_seal_eq", asc, desc, 1) == 1 and k.f("eve_val_eq", asc, desc) == 1)
    row(fam, "maps one value apart: eve_seal_eq 0 (neg 1), eve_val_eq 0",
        k.f("eve_seal_eq", asc, oth, 1) == 0 and k.f("eve_val_eq", asc, oth) == 0)
    def record(epoch):
        r = hmap(k, [(box(k, 1), box(k, 2)), (box(k, 3), dbl(k, 2.5))])
        band = struct.pack("<QQ", epoch, 0) + bytes(L.EXTCID_ATTEST_SIZE - 16)
        k.write(r + L.EXTCID_ATTEST_OFF, band)
        k.write(r + L.EXTCID_FLAGS_OFF, struct.pack("<I", k.flags(r) | L.EXTCID_F_EXT | L.EXTCID_F_ATTESTED | L.EXTCID_F_HAS_EPOCH))
        k.f("seal_block", r, G("ROOT_PAYLOAD_SIZE")); return r
    r3, r4 = record(3), record(4)
    row(fam, "two records equal in entries (a double among them) attested in epochs 3 and 4: eve_seal_eq 0 (neg 0 and 1), eve_val_eq 0",
        k.f("eve_seal_eq", r3, r4, 0) == 0 and k.f("eve_seal_eq", r3, r4, 1) == 0 and k.f("eve_val_eq", r3, r4) == 0)
    row(fam, "a record with itself: eve_val_eq 1, eve_seal_eq 1",
        k.f("eve_val_eq", r3, r3) == 1 and k.f("eve_seal_eq", r3, r3, 1) == 1)
    # A0 ruling (2), 2026-10-23: a kernel keyword (string_intern then string_to_keyword — the path the retired
    # kernel interpreter's ev_elem_block took; no keyword table, one block per build) images by content — SHA-256([KEYWORD_CID][count][0 × 4][':' name]),
    # ALIAS (`=` to the program keyword 'kwlf', which images apart: MD-1)
    def kw(name):
        p = k.f("alloc_block", 3); k.write(p, name)
        return k.f("string_to_keyword", k.f("string_intern", p, len(name)))
    ka, kb = kw(b"a"), kw(b"a")
    va, vb = vec(k, [ka]), vec(k, [kb])
    s = k.f("eve_slot_child", va + G("VEC_TAIL_OFF")) + G("VEC_NODE_CHILDREN_OFF")
    kcid = struct.pack("<QQ", i64("KEYWORD_CID_LO"), i64("KEYWORD_CID_HI"))
    want = hashlib.sha256(kcid + struct.pack("<I", 2) + bytes(4) + b":a").digest()
    row(fam, "a kernel keyword :a in a vector slot: its image SHA-256([CID][2][0×4][':a']), ALIAS",
        k.f("eve_slot_child", s) == ka and k.read(s + L.EXTCID_SHA_OFF, 32) == want
        and u32(k, s + L.EXTCID_FLAGS_OFF) & G("EXTCID_F_ALIAS") != 0, f"{ka} {k.f('eve_slot_child', s)}")
    row(fam, "two kernel-built [:a] vectors (two keyword blocks): eve_seal_eq 1 (neg 0 and 1), eve_val_eq 1, one SHA",
        ka != kb and k.f("eve_seal_eq", va, vb, 0) == 1 and k.f("eve_seal_eq", va, vb, 1) == 1
        and k.f("eve_val_eq", va, vb) == 1 and k.sha(va) == k.sha(vb))

def align_rows(path):
    fam = "ALIGN"
    D, R = G("DESC_SIZE"), G("REGION_SIZE")
    for owned in (0, 1):
        k = L.fresh(path)
        if owned: k.f("alloc_set_current_thread_id", 1)
        out = k.f("alloc_block", 4)                         # alloc_page_info's 40-byte answer
        who = "an owned instance" if owned else "a fresh kernel"
        def page_bad(pg, ps, bs, nat):
            doff, nb, bm = u32(k, pg + G("PHV2_DATA_OFF")), u32(k, pg + G("PHV2_TOTAL_BLOCKS")), u32(k, pg + G("PHV2_BM_OFF"))
            bad = []
            if doff % 16: bad.append(f"page {pg:#x} ({ps} B, {nb} blocks): DATA_OFF {doff} = {doff % 16} mod 16")
            if doff - nb * D < bm + ((nb + 7) // 8 + 15) // 16 * 16: bad.append(f"page {pg:#x}: its descriptor table over its bitmap")
            if doff + nb * bs > ps: bad.append(f"page {pg:#x}: {nb} blocks past its {ps} B")
            if (pg + doff + (nb - 1) * bs) % nat: bad.append(f"page {pg:#x}: its last block off {nat}-alignment")
            if u32(k, pg + G("PHV2_RQ_OFF")):                  # a page minted with its queue (an id-less mint has none;
                k.f("alloc_page_info", pg + doff, out)          # an owner may adopt one, still queue-less: page_no_queue)
                if u32(k, out + 24) != nb: bad.append(f"page {pg:#x}: queue capacity {u32(k, out + 24)} != {nb} blocks")
            return bad
        for c in range(15):
            bs = k.f("class_to_block_size", c); nat = min(16, bs); limit = 2 * (R // (bs + D)) + 64
            pages, bad, p, ps, n = {}, [], None, 0, 0
            # the allocator's own blocks, from the first until one lies past the first page
            while n < limit and len(pages) < 2:
                b = k.f("alloc_block", c); n += 1
                if b <= 0: bad.append(f"alloc_block -> {b}"); break
                if b % nat: bad.append(f"block {b:#x}: {b % 16} mod 16"); break
                if p is None or not p <= b < p + ps:
                    k.f("alloc_page_info", b, out)
                    p, ps = u32(k, out), u32(k, out + 12)
                    bad += page_bad(p, ps, bs, nat); pages[p] = ps
            if len(pages) < 2: bad.append(f"{n} blocks, never past the first page")
            # every page size the allocator mints, minted by its own mint (an id-less instance's is 1 MB, no queue)
            sizes = []
            for want in (65536, 262144, R):
                pg = k.f("alloc_page_for_thread", c, want, 1 if owned else 0)
                if pg <= 0: bad.append(f"alloc_page_for_thread({c}, {want}) -> {pg}"); continue
                got = u32(k, pg + G("PHV2_PAGE_SIZE")); sizes.append(got)
                bad += page_bad(pg, got, bs, nat)
            row(fam, f"{who}: class {c} ({bs} B): {n} blocks over {len(pages)} pages, and pages minted at {sorted(set(sizes))} B — "
                     f"every block {nat}-aligned, every DATA_OFF 16-aligned, the table past the bitmap"
                     + ", every queued page's queue valid", not bad, "; ".join(bad[:3]))

def static_rows(path):
    """a block on no allocator page — a region whose base carries no PAGE_MAGIC, as a program's static constant's does
    (a string literal's block in the template's data, which a v3 slot names where v2 embedded the value: A4's sbprobe
    element 2) — is answered, never divided by"""
    fam = "STATIC"
    R, H = G("REGION_SIZE"), G("HEADER_SIZE")
    for owned in (0, 1):
        k = L.fresh(path)
        if owned: k.f("alloc_set_current_thread_id", 1)
        who = "an owned instance (id 1)" if owned else "a fresh kernel"
        b = k.f("alloc_block", 4)
        ans = (k.f("alloc_kstat_block_free", b), k.f("free_block_off", b), k.f("alloc_kstat_block_free", b))
        row(fam, f"{who}: a page block: alloc_kstat_block_free live 0, free_block_off 1, then free 1", ans == (0, 1, 1), str(ans))
        # a region no allocator claimed, two below the top of v3_layout's 2048-page floor: its base word 0, as the static
        # region's is (sbprobe2: region 16842752, first u32 0)
        reg = H + ((2048 * 65536 - H) // R - 2) * R
        if any(k.read(reg, 4096)):
            row(fam, f"{who}: region {reg:#x} reads zero before the row writes it", False); continue
        s = reg + 0x4D0                                   # a literal "s" as the template lays one: CID, length, its byte
        k.write(s, struct.pack("<QQ", i64("STRING_LEAF_CID_LO"), i64("STRING_LEAF_CID_HI")) + struct.pack("<I", 1) + b"s")
        before = k.read(reg, R)
        ans = (k.f("alloc_kstat_block_free", s), k.f("free_block_off", s), k.f("alloc_kstat_free_as", s, 1),
               k.f("alloc_kstat_block_free", s), k.read(reg, R) == before)
        row(fam, f"{who}: a block in a region with no PAGE_MAGIC: alloc_kstat_block_free -1, free_block_off 0, "
                 f"alloc_kstat_free_as(id 1) 0, the query again -1, the region byte-identical",
            ans == (-1, 0, 0, -1, True), str(ans))
        # the query's other edges: below the slab header, past the memory, a page's own header bytes (before its blocks)
        ans = (k.f("alloc_kstat_block_free", 4096), k.f("alloc_kstat_block_free", -(1 << 20)),
               k.f("alloc_kstat_block_free", region_base(b) + 64))
        row(fam, f"{who}: below the header, past the memory, inside a page's header: -1 each", ans == (-1, -1, -1), str(ans))
        # the page queries (A0's arbitration of 7:52 AM ET): rt_kstat_page_owner -1, alloc_page_info's 11 fields 0 (page 0:
        # no allocator page), alloc_page_label -1 for an off on no page; a page block's answers are its page header's words
        out = k.f("alloc_block", 4)                       # alloc_page_info's 44-byte row, in a 64-byte block
        def info(o):
            k.write(out, b"\xA5" * 64); k.f("alloc_page_info", o, out)
            return [u32(k, out + 4 * i) for i in range(11)], k.read(out + 44, 20) == b"\xA5" * 20
        b2 = k.f("alloc_block", 4)
        (f2, tail2) = info(b2); pg = f2[0]
        ans = (pg != 0 and pg <= b2 < pg + u32(k, pg + G("PHV2_PAGE_SIZE")) and u32(k, pg) == G("PAGE_MAGIC"),
               f2[1] == u32(k, pg + G("PHV2_OWNER")) == k.f("rt_kstat_page_owner", b2),
               k.f("alloc_page_label", b2) == u32(k, pg + G("PHV2_LABEL")), tail2)
        row(fam, f"{who}: a page block: alloc_page_info names its page (PAGE_MAGIC, the block inside), its owner field = "
                 f"rt_kstat_page_owner = PHV2_OWNER, alloc_page_label = PHV2_LABEL, nothing past the row's 44 bytes written",
            all(ans), str(ans))
        before = k.read(reg, R)
        (fs, tails) = info(s)
        ans = (k.f("rt_kstat_page_owner", s), fs == [0] * 11, tails, k.f("alloc_page_label", s), k.read(reg, R) == before)
        row(fam, f"{who}: a block in a region with no PAGE_MAGIC: rt_kstat_page_owner -1, alloc_page_info's 11 fields 0 "
                 f"(nothing past them), alloc_page_label -1, the region byte-identical",
            ans == (-1, True, True, -1, True), str(ans))
        edges = []
        for o in (4096, -(1 << 20)):
            (fe, te) = info(o)
            edges.append((k.f("rt_kstat_page_owner", o), fe == [0] * 11 and te, k.f("alloc_page_label", o)))
        row(fam, f"{who}: below the header and past the memory: rt_kstat_page_owner -1, alloc_page_info all 0, "
                 f"alloc_page_label -1", edges == [(-1, True, -1)] * 2, str(edges))

_PR = {}
def world(paths):
    """a World of one thread over kernel + runtime + the program-runtime module (the tree's mirror, assembled once as the
    dsl-port-gate assembles it, unless --pr names one)"""
    kp, rp, pp = paths
    if pp is None:
        if "pp" not in _PR:
            d = tempfile.mkdtemp(prefix="v3slot-pr-"); _PR["pp"] = os.path.join(d, "program-runtime.wasm")
            subprocess.check_call(["wat2wasm", "--enable-threads", "--enable-exceptions",
                                   os.path.join(KDIR, "program-runtime.wat"), "-o", _PR["pp"]])
        pp = _PR["pp"]
    sys.path.insert(0, os.path.join(L.VS, "toolchain", "wasm-threads", "tests"))
    import kernel_direct_pin_retire_threads as H
    W = H.World(kp, rp, pp, 1)
    return W, W.t[0]

def key_free_rows(paths):
    fam = "KEY-FREE"
    W, t = world(paths); K, R, P = t.K, t.R, t.P
    def text(s):                                      # the bytes of s in a block of their own: (pointer, length)
        b = K["alloc_block"](4); ctypes.memmove(W.base + b, s, len(s)); return b, len(s)
    pres, absent = text(b"present-key"), text(b"absent-key")
    mint = lambda kt: P["leg:k.tks"](*kt)            # the emitter's key: k.tks over the text, one fresh leaf a call
    m = K["hm_assoc_off"](K["hm_create"](), mint(pres), R["runtime_box_i32"](1))
    out = K["alloc_block"](4)
    def c4(): K["alloc_census"](4, out); return W.ld(out + 8)
    BOOL_T, BOOL_F = -1414812757, -2004318072         # the BOOL blocks' type words (program_runtime.vs $k7tokey's arms)
    N = 2000
    for label, step, right in (
            ("absent gets (r.g)", lambda: P["leg:r.g"](m, mint(absent)), lambda r: K["eve_is_nil"](r) == 1),
            ("present gets (r.cp then r.g, as hash-map-get-arm: two mints)",
             lambda: (P["leg:r.cp"](m, mint(pres)), P["leg:r.g"](m, mint(pres)))[1],
             lambda r: W.bytes_at(r, 16) == INT32_CID and W.ld(r + 16) == 1),
            ("absent contains? (r.cp)", lambda: P["leg:r.cp"](m, mint(absent)), lambda r: W.ld(r) == BOOL_F),
            ("present contains? (r.cp)", lambda: P["leg:r.cp"](m, mint(pres)), lambda r: W.ld(r) == BOOL_T)):
        before = c4(); wrong = 0
        for _ in range(N):
            if not right(step()): wrong += 1
        after = c4()
        row(fam, f"{N} {label}: every answer right, class-4 blocks in use {before} -> {after} (no key kept)",
            wrong == 0 and after == before, f"wrong {wrong}, class 4 +{after - before}")

def slab_full_rows(paths):
    fam = "SLAB-FULL"
    # oom_blk's code: the site label it hands $slab_full, two i64 words and a length, read from the source
    m = re.search(r'\(wasm/defn- oom_blk \{:return :none\} \[\]\s*\(slab_full \(wasm/i64-const "(-?\d+)"\) '
                  r'\(wasm/i64-const "(-?\d+)"\) (\d+)\)\)', open(os.path.join(KDIR, "program_runtime.vs"), encoding="utf-8").read())
    if not row(fam, "oom_blk's code read from program_runtime.vs", m is not None): return
    label = (struct.pack("<q", int(m[1])) + struct.pack("<q", int(m[2])))[:int(m[3])].decode("utf-8")
    want = "out of memory: no memory left in the slab, building " + label
    MiB, CTR, LAST = G("REGION_SIZE"), G("REGION_CTR_OFF"), G("LAST_SOUND_REGION_SLOT")
    W, t = world(paths)
    strleaf, boxi = t.P["prog:vs.core/rt-strleaf"], t.R["runtime_box_i32"]
    def call(b):                                      # rt-strleaf of box b's length: (the trap or None, the block, stderr lines)
        W.fd_out.clear()
        try: r = strleaf(b); return None, r, []
        except Exception as e: return e, None, [s for fd, s in W.fd_out if fd == 2]
    b = boxi(3 * MiB - 24)                            # each box made before the counter is read (its page claimed first)
    c0 = W.ld(CTR); e, r, _ = call(b); c1 = W.ld(CTR)
    ok = (e is None and r == G("HEADER_SIZE") + c0 * MiB and W.bytes_at(r, 16) == struct.pack("<QQ", i64("STRING_LEAF_CID_LO"),
          i64("STRING_LEAF_CID_HI")) and W.ld(r + 16) == 3 * MiB - 24 and c1 == c0 + 3)
    row(fam, f"a 3-region run below the ceiling (from region {c0}): a STRING_LEAF block of 3 MiB - 24 B at the run's "
             f"first region, the counter +3", ok, f"trap={e} r={r} counter {c0}->{c1}")
    boxi(0); c = W.ld(CTR); n = LAST + 2 - c          # regions c..LAST are sound; LAST+1, the run's n-th, is refused
    b = boxi(n * MiB - 24)
    if not row(fam, f"the run's box made in a page already claimed (the counter still {c})", W.ld(CTR) == c, str(W.ld(CTR))): return
    e, r, err = call(b)
    ok = (2 <= n and c <= LAST and e is not None and "unreachable" in str(e) and any(want in s for s in err)
          and W.ld(CTR) >= LAST + 2)
    row(fam, f"a {n}-region run from region {c}: its last claim (slot {LAST + 1}) refused at the ceiling inside "
             f"alloc_sized's multi-region loop — oom_blk's line on stderr ('{want}'), then the trap", ok,
        f"trap={str(e).splitlines()[0] if e else None} stderr={err!r:.300} counter={W.ld(CTR)}")
    b = boxi(2 * MiB - 24); c = W.ld(CTR); e, r, err = call(b)
    ok = c > LAST and e is not None and "unreachable" in str(e) and any(want in s for s in err)
    row(fam, f"a 2-region run whose first claim (slot {c}) is refused: the same line, then the trap (the control)", ok,
        f"trap={str(e).splitlines()[0] if e else None} stderr={err!r:.300}")

def main():
    args, opt = [], {}
    a = sys.argv[1:]
    while a:
        x = a.pop(0)
        if x in ("--runtime", "--pr", "--only"): opt[x] = a.pop(0)
        else: args.append(x)
    path = args[0] if args else L.KERNEL_WASM
    rt = opt.get("--runtime", os.path.join(KDIR, "runtime.wasm"))
    only = set(opt["--only"].split(",")) if "--only" in opt else None
    k = L.fresh(path)
    for fam, fn, arg in (("SLOT", slot_rows, k), ("DEFER", defer_rows, k), ("IMAGE", image_rows, k),
                         ("ATTEST-IMAGE", attest_rows, k), ("VEC-OWN", vec_own_rows, k), ("EQ", eq_rows, k),
                         ("RESOLVE", resolve_rows, path), ("ALIGN", align_rows, path),
                         ("STATIC", static_rows, path), ("SLAB-FULL", slab_full_rows, (path, rt, opt.get("--pr"))),
                         ("KEY-FREE", key_free_rows, (path, rt, opt.get("--pr")))):
        if only is not None and fam not in only: continue
        try: fn(arg)
        except Exception as e: row(fam, f"raised {type(e).__name__}: {e}", False)
    fams = ("SLOT", "DEFER", "IMAGE", "ATTEST-IMAGE", "VEC-OWN", "RESOLVE", "EQ", "ALIGN", "STATIC", "SLAB-FULL",
            "KEY-FREE")
    if only is not None: fams = tuple(f for f in fams if f in only)
    for fam in fams:
        print(f"{fam} {'PASS' if fam in FAILS and not FAILS[fam] else 'FAIL'}")
    sys.exit(0 if all(fam in FAILS and not FAILS[fam] for fam in fams) else 1)

if __name__ == "__main__":
    main()
