#!/usr/bin/env python3
"""P8 (eve's doc/network-atoms/IMPL-PLAN.md §4.4, §9 A9) kernel-direct probe (tooling, not product code): python `wasmtime`
over kernel.wasm alone, one shared memory, the harness of vs/test-xfail/retirement-epochs/kernel_direct.py.

THE ROUND TRIP. Kernel A builds values with the kernel's own writers (an int map, a nested map as a value, a string
value, a 70-element vector, a vector built under the defer-seal flag, a list, a program DOUBLE in a vector, a SET root
as a value). Every block reachable from the root is cut to its WIRE IMAGE by A's eve_block_image, and its key derived
here independently of the kernel: sha256(image) = the block's SHA @80 (a set root: XOR 0xEE..); a string / keyword's
canonical bytes [CID 16][len][0][bytes] hashed by Python's hashlib = the band its parent's image carries. A FRESH
kernel B adopts every image under its key (eve_block_adopt) and reads the values back through the kernel's own readers
(hm_get_off, vec_nth_off, list_first_off, the counts).

R1  every image hashes to its key (A's seal), and every string band is the SHA-256 of its canonical bytes
R2  B adopts every image; adopting one again answers the same block (dedup)
R3  B's root reads back: every int, the nested map, the string's bytes, both vectors (70 and the deferred 40), the list,
    the DOUBLE's box bytes, the set root's flag
R4  B re-cuts every adopted collection block to the same image (eve_block_image), its SHA @80 the key
R5  the same assoc on A's root and B's adopted root seals to the same SHA (content addressing survives adoption); a deep
    one too (a path copy through adopted nodes holding unresolved references by content)
R6  a kernel holding only the root: its child is not resident (eve_slot_resolve -1, the by-SHA fault); the slot is
    not patched by a resolve
R7  refusals: a wrong key -2, a malformed image -6, an image past every class -3
R8  retire frees no adopted block (an adopted 100-key map, a path copy, retire_tree_diff_keep): every block lives in a
    BLOCK PAGE, an adopted region rt_emit refuses, so every key still looks up and both trees read (Phase 3 unit 3.2)
R9  the read Bloom: a lookup in B marks the 4 bits of exactly one node (the node it ended in), and the swap answers it
R10 BLOCK PAGES (Phase 3 unit 3.2, eve's doc/network-atoms/reports/phase-3.md): a 5,000-element vector's blocks fill two
    class-14 pages; the current page is refused eviction, the full one is released (eve_region_release) and exactly its
    keys stop looking up; a slot naming a released block resolves -1 (the by-SHA fault) until the block is adopted again,
    into another page, with the same image; the vector then reads whole. A scalar slot naming a block page of a gone
    generation is answered by a box rebuilt from its band (eve_slot_child). The released region is reused by the next
    block page, under a new generation, once past the epoch gate — and not while a form holds it (region_hold_add)

usage: kernel_direct_block.py [<kernel.wasm>]
"""
import ctypes, hashlib, importlib.util, os, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

HEADER, REGION = 65536, 1 << 20
EE = bytes([0xEE] * 32)
STRING_LEAF_CID = struct.pack('<qq', -7523094288207667918, -6148914691236517206)
TIER2 = {struct.pack('<qq', -1519143629599610134, -1229782938247303442): 0,   # nil
         struct.pack('<qq', -8608480567731124088, -7378697629483820647): 0,   # false
         struct.pack('<qq', -6076574518398440533, -4268070197446523708): 0,   # true
         struct.pack('<qq', -3399988123389603631, -3110627571200329453): 4,   # int32
         struct.pack('<qq', -651061555542690058, -795741901218843404): 8,     # float64
         struct.pack('<qq', -723401728380766731, -868082074056920077): 8,     # long
         struct.pack('<qq', -651061555542690058, 2336350489177837653): 8,     # program DOUBLE (UPA2dbl)
         struct.pack('<qq', -651061555542690058, 2334956342793556053): 16}    # program LONG (UPA2lng)
FLAT_TK = {0x6b657977, 0x6269676e, 0x62646563, 0x7261746f, 0x6b776c66, 0x63686c66}
T_MAP, T_HB, T_HC, T_VEC, T_LIST = 0xED, 0x01, 0x03, 0x12, 0x13


def wb(k, off, data): ctypes.memmove(k.base() + off, data, len(data))
def rb(k, off, n): return ctypes.string_at(k.base() + off, n)
def xor(a, b): return bytes(x ^ y for x, y in zip(a, b))
def u32(b, o): return struct.unpack_from('<I', b, o)[0]
def popc(x): return bin(x & 0xffffffff).count("1")


def scratch(k, n):
    """a block whose allocation holds >= n bytes"""
    for cls, size in ((3, 32), (5, 128), (6, 288), (7, 576), (8, 832), (9, 1088), (10, 1600), (11, 2112), (12, 3200),
                      (13, 4224), (14, 10240)):
        if n <= size:
            b = k.f("alloc_block", cls); assert b > 0, (b, n); return b
    assert n <= REGION, n
    b = k.f("claim_region"); assert b > 0, (b, n); return b   # a whole 1 MB region for a buffer past every class


def put(k, data):
    b = scratch(k, max(len(data), 1)); wb(k, b, data); return b


def image(k, b):
    n = k.f("eve_block_image", b, 0, 0)
    if n <= 0: return None
    d = scratch(k, n)
    m = k.f("eve_block_image", b, d, n)
    assert m == n, (m, n)
    return rb(k, d, n)


def set_root(k, b):
    return rb(k, b + 256, 1)[0] == T_MAP and rb(k, b, 8) == struct.pack('<q', -7378697629483820647) and rb(k, b + 517, 1)[0] & 1


def slot_positions(img):
    """the block offsets (>= 256) of the inner slots the seal masks, read off the IMAGE (the kernel's layouts)"""
    tag, n = img[0], len(img)
    if tag in (T_MAP, T_LIST): return [261]
    if tag == T_VEC: return [273, 529] if n == 529 else [265 + 256 * i for i in range((n - 9) // 256)]
    pos = []
    if tag == T_HB:
        cc, dc = popc(u32(img, 9)), popc(u32(img, 5))
        pos += [269 + 256 * i for i in range(cc)]
        kv, cnt = 13 + cc * 256 + dc * 16, dc
    elif tag == T_HC:
        kv, cnt = 37, img[1]
    else:
        raise ValueError(tag)
    for _ in range(cnt):
        klen = u32(img, kv); vlen = u32(img, kv + 4 + klen); v = kv + 8 + klen
        if vlen == 256: pos.append(256 + v)
        kv = v + vlen
    return pos


def canon(k, v):
    """a value block's canonical bytes, or None (not a value kind)"""
    head = rb(k, v, 24)
    if head[:16] == STRING_LEAF_CID:
        n = u32(head, 16); return head[:20] + bytes(4) + rb(k, v + 24, n)
    tk = u32(head, 0)
    if tk in FLAT_TK:
        n = u32(head, 16)
        return head[:4] + bytes(12) + head[16:20] + (head[20:24] if tk == 0x63686c66 else bytes(4)) + rb(k, v + 24, n)
    return None


def walk(k, b, out, strings, bands):
    """every block of the tree at b in out {key: image}; value blobs in out too, strings counted"""
    img = image(k, b)
    assert img is not None, f"no image of {b}"
    own = rb(k, b + 80, 32)
    kd.check(f"R1 image of block {b} (tag {img[0]:#04x}, {len(img)} B) hashes to its SHA @80", hashlib.sha256(img).digest() == own)
    key = xor(own, EE) if set_root(k, b) else own
    out[key] = img
    for pos in slot_positions(img):
        band = img[pos - 256 + 80: pos - 256 + 112]
        if band == bytes(32): continue
        if band[:16] in TIER2 and band[16 + TIER2[band[:16]]:] == bytes(16 - TIER2[band[:16]]): continue
        child = struct.unpack('<I', rb(k, b + pos + 16, 4))[0]
        assert child >= HEADER, (b, pos, child)
        c = canon(k, child)
        if c is not None:
            bands.append((band, hashlib.sha256(c).digest()))
            out[band] = c; strings.append(c)
        else:
            ck = walk(k, child, out, strings, bands)
            kd.check(f"R1 the band of slot {pos} of {b} is its child's key", ck == band, (ck.hex()[:16], band.hex()[:16]))
    return key


def adopt(k, img, key):
    return k.f("eve_block_adopt", put(k, img), len(img), put(k, key))


def mkvec(k, vals):
    v = k.f("vec_create")
    for x in vals: v = k.f("vec_conj_off", v, x)
    return v


def mkstr(k, s):
    return k.f("string_create", put(k, s), len(s))


def dbl(k, d):
    b = k.f("alloc_block", 3)
    wb(k, b, struct.pack('<qqdq', -651061555542690058, 2336350489177837653, d, 0)); return b


def flat(k, tk, body, w20=0):
    """a flat-bytes value block as the program runtime lays one out (kwlf / chlf: typekey @0, zeros @4..15, count @16,
    the word @20, the bytes @24)"""
    b = scratch(k, 24 + len(body))
    wb(k, b, struct.pack('<I', tk) + bytes(12) + struct.pack('<II', len(body), w20) + body); return b


def build(k):
    """the corpus value, built by kernel k's writers; answers {name: (key-box-int, value)} and the root"""
    m = k.mkmap(40)
    inner = k.mkmap(3, 500)
    s = mkstr(k, b"hello wire")
    v70 = mkvec(k, [k.box(i) for i in range(70)])
    k.f("eve_defer_seal_set", 1)
    vdef = mkvec(k, [k.box(1000 + i) for i in range(40)])
    k.f("eve_defer_seal_set", 0)
    l = k.f("list_create")
    for i in range(5): l = k.f("list_conj_off", l, k.box(i))
    vd = mkvec(k, [dbl(k, 2.5), dbl(k, -0.125)])
    st = k.f("hm_set_flag", k.mkmap(5, 700), 1)
    vs_ = mkvec(k, [mkstr(k, b"a"), mkstr(k, b"bb"), mkstr(k, b""), mkstr(k, b"x" * 5000), mkstr(k, "ünï".encode())])
    kw = flat(k, 0x6b776c66, b":topic")
    ch = flat(k, 0x63686c66, b"\xc3\xa9", 0xe9)
    for key, val in ((1000, inner), (2000, s), (3000, v70), (4000, vdef), (5000, l), (6000, vd), (7000, st), (8000, vs_),
                     (8100, kw), (8200, ch)):
        m = k.f("hm_assoc_off", m, k.box(key), val)
    return m


def get(k, root, key): return k.f("hm_get_off", root, k.box(key))
def ival(k, v): return struct.unpack('<i', rb(k, v + 16, 4))[0]


def main(path):
    A = kd.fresh(path)
    rootA = build(A)
    out, strings, bands = {}, [], []
    rkey = walk(A, rootA, out, strings, bands)
    kd.check("R1 every string band is the SHA-256 of its canonical bytes", bands and all(b == h for b, h in bands), len(bands))
    print(f"INFO {len(out)} blobs ({len(strings)} value blobs) from kernel A's root")

    B = kd.fresh(path)
    offs = {key: adopt(B, img, key) for key, img in out.items()}
    bad = {key.hex()[:16]: o for key, o in offs.items() if o <= 0}
    kd.check("R2 B adopts every image under its key", not bad, bad)
    again = [adopt(B, out[key], key) == offs[key] for key in list(out)[:5]]
    kd.check("R2 adopting an image again answers the same block", all(again))

    rootB = offs[rkey]
    kd.check("R3 count", B.f("hm_count", rootB) == A.f("hm_count", rootA), (B.f("hm_count", rootB), A.f("hm_count", rootA)))
    kd.check("R3 every int value", all(ival(B, get(B, rootB, i)) == i for i in range(40)))
    inner = get(B, rootB, 1000)
    kd.check("R3 the nested map", all(ival(B, get(B, inner, 500 + j)) == j for j in range(3)))
    s = get(B, rootB, 2000)
    kd.check("R3 the string value's bytes", rb(B, s, 16) == STRING_LEAF_CID and rb(B, s + 24, 10) == b"hello wire",
             rb(B, s, 34))
    v70 = get(B, rootB, 3000)
    kd.check("R3 the 70-element vector", B.f("vec_count", v70) == 70 and all(ival(B, B.f("vec_nth_off", v70, i)) == i for i in range(70)))
    vdef = get(B, rootB, 4000)
    kd.check("R3 the vector built under the defer flag",
             B.f("vec_count", vdef) == 40 and all(ival(B, B.f("vec_nth_off", vdef, i)) == 1000 + i for i in range(40)))
    l = get(B, rootB, 5000)
    kd.check("R3 the list", B.f("list_count", l) == 5 and ival(B, B.f("list_first_off", l)) == 4)
    vd = get(B, rootB, 6000)
    d0 = B.f("vec_nth_off", vd, 0)
    kd.check("R3 the program DOUBLE's box", rb(B, d0, 24) == struct.pack('<qqd', -651061555542690058, 2336350489177837653, 2.5),
             rb(B, d0, 24).hex())
    vs_ = get(B, rootB, 8000)
    want = [b"a", b"bb", b"", b"x" * 5000, "ünï".encode()]
    got = [rb(B, B.f("vec_nth_off", vs_, i) + 24, len(w)) for i, w in enumerate(want)]
    kd.check("R3 a vector of strings (empty, 5,000 B, UTF-8)", B.f("vec_count", vs_) == 5 and got == want and
             all(rb(B, B.f("vec_nth_off", vs_, i), 16) == STRING_LEAF_CID for i in range(5)))
    kw = get(B, rootB, 8100); ch = get(B, rootB, 8200)
    kd.check("R3 a keyword value (kwlf)", rb(B, kw, 30) == struct.pack('<I', 0x6b776c66) + bytes(12) + struct.pack('<II', 6, 0) + b":topic")
    kd.check("R3 a char value (chlf) keeps its code point", rb(B, ch, 26) == struct.pack('<I', 0x63686c66) + bytes(12) + struct.pack('<II', 2, 0xe9) + b"\xc3\xa9")
    st = get(B, rootB, 7000)
    kd.check("R3 the set root carries its flag and its entries",
             rb(B, st + 517, 1)[0] & 1 == 1 and all(ival(B, get(B, st, 700 + j)) == j for j in range(5)))

    reimg = [image(B, o) == out[key] and rb(B, o + 80, 32) in (key, xor(key, EE))
             for key, o in offs.items() if out[key][0] in (T_MAP, T_HB, T_HC, T_VEC, T_LIST)]
    kd.check("R4 B re-cuts every adopted collection block to the same image", reimg and all(reimg), f"{sum(reimg)}/{len(reimg)}")

    a2 = A.f("hm_assoc_off", rootA, A.box(9999), A.box(1)); b2 = B.f("hm_assoc_off", rootB, B.box(9999), B.box(1))
    kd.check("R5 the same assoc seals alike in A and on B's adopted root", rb(A, a2 + 80, 32) == rb(B, b2 + 80, 32))
    a3 = A.f("hm_assoc_off", rootA, A.box(7), A.box(77)); b3 = B.f("hm_assoc_off", rootB, B.box(7), B.box(77))
    kd.check("R5 a deep assoc (a path copy through adopted nodes) seals alike", rb(A, a3 + 80, 32) == rb(B, b3 + 80, 32))
    kd.check("R5 and reads back", ival(B, get(B, b3, 7)) == 77 and ival(B, get(B, b3, 8)) == 8)

    C = kd.fresh(path)
    rootC = adopt(C, out[rkey], rkey)
    slot = rootC + 261
    before = rb(C, slot, 256)
    kd.check("R6 a kernel with only the root: its child is not resident (-1)", rootC > 0 and C.f("eve_slot_resolve", slot) == -1)
    kd.check("R6 a resolve does not write the slot", rb(C, slot, 256) == before)
    child_key = before[80:112]
    ck = adopt(C, out[child_key], child_key)
    kd.check("R6 once the child is adopted the slot resolves to it, unpatched",
             C.f("eve_slot_resolve", slot) == ck and rb(C, slot, 256) == before)

    kd.check("R7 a wrong key is refused (-2)", adopt(C, out[rkey], hashlib.sha256(b"x").digest()) == -2)
    junk = bytes([0x01]) + bytes(40)
    kd.check("R7 a malformed image is refused (-6)", adopt(C, junk, hashlib.sha256(junk).digest()) == -6)
    big = STRING_LEAF_CID + struct.pack('<II', 11000, 0) + bytes(11000)
    kd.check("R7 an image past every class is refused (-3)", adopt(C, big, hashlib.sha256(big).digest()) == -3)

    # R8 an adopted 100-key int map, a path copy, and the retire of the old tree against the new
    A8 = kd.fresh(path); m8 = A8.mkmap(100)
    out8 = {}; k8 = walk(A8, m8, out8, [], [])
    B8 = kd.fresh(path); offs8 = {key: adopt(B8, img, key) for key, img in out8.items()}
    r8 = offs8[k8]; n8 = B8.f("hm_assoc_off", r8, B8.box(5), B8.box(999))
    for _ in range(3): B8.f("retire_epoch_inc")
    kd.check("R8 before: the adopted root's key looks up", B8.f("eve_block_lookup", put(B8, k8)) == r8)
    rel = B8.f("retire_tree_diff_keep", r8, n8, 0)
    gone = [key for key in out8 if B8.f("eve_block_lookup", put(B8, key)) == 0]
    kd.check("R8 retire frees no adopted block: every key still looks up", not gone, (rel, len(gone)))
    kd.check("R8 both trees read", ival(B8, get(B8, n8, 5)) == 999 and ival(B8, get(B8, r8, 5)) == 5 and
             ival(B8, get(B8, n8, 50)) == 50)

    bl = B.f("alloc_block", 7); wb(B, bl, bytes(512))
    kd.check("R9 no read Bloom installed at first", B.f("eve_read_bloom_swap", bl) == 0)
    v = get(B, b3, 7)
    bits = rb(B, bl, 512)
    on = {i * 8 + j for i, byte in enumerate(bits) for j in range(8) if byte >> j & 1}
    kd.check("R9 the lookup set 1..4 bits (one node's marks), and read right", 1 <= len(on) <= 4 and ival(B, v) == 77, len(on))
    kd.check("R9 the swap answers the Bloom it replaces", B.f("eve_read_bloom_swap", 0) == bl)

    r10(path, B, rootB)
    sys.exit(0 if kd.ok_all else 1)


PAGE_MAGIC, BLKP = 0x50414745, 0x504B4C42   # the kernel's PAGE_MAGIC 1346455365; 'BLKP' little-endian


def page_of(off): return HEADER + (off - HEADER) // REGION * REGION


def stats(k):
    s = k.f("alloc_block", 3); k.f("eve_block_stats", s)
    return struct.unpack('<4i', rb(k, s, 16))


def r10(path, B, rootB):
    A = kd.fresh(path); v = mkvec(A, [A.box(i) for i in range(5000)])
    out = {}; rk = walk(A, v, out, [], [])
    D = kd.fresh(path)
    offs = {key: adopt(D, img, key) for key, img in out.items()}
    kd.check("R10 D adopts the vector's blocks", all(o > 0 for o in offs.values()), len(out))
    pages = {}
    for key, o in offs.items():
        pages.setdefault(page_of(o), []).append(key)
    hdr = {b: rb(D, b, 64) for b in pages}
    kd.check("R10 every adopted block lies in a block page (PAGE, owner adopted, the CID's two markers)",
             all(u32(h, 0) == PAGE_MAGIC and u32(h, 4) == BLKP and u32(h, 16) == BLKP and u32(h, 44) == 2147483646
                 for h in hdr.values()), {hex(b): h[:20].hex() for b, h in hdr.items()})
    node14 = sorted((u32(h, 12), b) for b, h in hdr.items() if u32(h, 20) == 14)
    kd.check("R10 the vector's nodes fill two class-14 pages", len(node14) >= 2, node14)
    st = stats(D)
    kd.check("R10 the receipts: entries = blocks adopted; block pages made (the ints' box page among them)",
             st[0] == len(out) and st[2] >= len(pages), (st, len(out), len(pages)))
    full, cur = node14[0][1], node14[-1][1]
    kd.check("R10 the current page is refused eviction", D.f("eve_region_release", cur) == -1)
    keys = pages[full]
    stamp = D.f("eve_region_release", full)
    kd.check("R10 the full page is released", stamp >= 0, stamp)
    gone = [key for key in out if D.f("eve_block_lookup", put(D, key)) == 0]
    kd.check("R10 exactly the released page's keys stop looking up", sorted(gone) == sorted(keys), (len(gone), len(keys)))
    root = offs[rk]
    kept = [o for key, o in offs.items() if key not in keys]
    miss = [o + p for o in kept for p in slot_positions(image(D, o)) if rb(D, o + p + 80, 32) in keys]
    kd.check("R10 a slot naming a released block resolves -1 (the by-SHA fault)",
             miss and all(D.f("eve_slot_resolve", sl) == -1 for sl in miss), len(miss))
    again = {key: adopt(D, out[key], key) for key in keys}
    kd.check("R10 re-adopted, into another page, with the same image",
             all(o > 0 and page_of(o) != full and image(D, o) == out[key] for key, o in again.items()))
    kd.check("R10 the vector reads whole", D.f("vec_count", root) == 5000 and
             all(ival(D, D.f("vec_nth_off", root, i)) == i for i in range(0, 5000, 7)))
    # a scalar slot of a gone generation: a box slot of B's adopted root node (an int), its CID's generation word changed
    sc = B.f("alloc_block", 6)
    nd = B.f("eve_block_lookup", put(B, rb(B, rootB + 261 + 80, 32)))   # the map root's one child: its top node
    pos = [p for p in slot_positions(image(B, nd)) if rb(B, nd + p + 80, 16) in TIER2]
    src = nd + pos[0] if pos else 0
    if src:
        wb(B, sc, rb(B, src, 256)); g = u32(rb(B, sc, 16), 8); wb(B, sc + 8, struct.pack('<I', g + 1000))
    kd.check("R10 a scalar slot of a gone generation: resolve -1, eve_slot_child rebuilds its box from the band",
             src and B.f("eve_slot_resolve", sc) == -1 and rb(B, B.f("eve_slot_child", sc), 32) == rb(B, sc + 80, 32),
             len(pos))
    # reuse: the released region, past the epoch gate, is the next block page's — not while held
    for _ in range(3): D.f("retire_epoch_inc")
    D.f("region_hold_add", full, 1)
    s1 = STRING_LEAF_CID + struct.pack('<II', 1000, 0) + b"h" * 1000
    o1 = adopt(D, s1, hashlib.sha256(s1).digest())
    kd.check("R10 a held released region is not reused", o1 > 0 and page_of(o1) != full, hex(page_of(o1)))
    D.f("region_hold_add", full, -1)
    s2 = STRING_LEAF_CID + struct.pack('<II', 2000, 0) + b"i" * 2000
    o2 = adopt(D, s2, hashlib.sha256(s2).digest())
    h2 = rb(D, page_of(o2), 64)
    kd.check("R10 once released by its holder it is the next block page's, under a new generation",
             page_of(o2) == full and u32(h2, 12) != u32(hdr[full], 12) and rb(D, o2 + 24, 2000) == b"i" * 2000,
             (hex(page_of(o2)), u32(h2, 12), u32(hdr[full], 12)))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm", "kernel.wasm"))
