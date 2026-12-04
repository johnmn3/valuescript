#!/usr/bin/env python3
"""MD-0, the canonical-form conformance gate (tooling, not product code): python `wasmtime` over kernel.wasm alone, the
harness of vs/test-xfail/retirement-epochs/kernel_direct.py (as kernel_direct_seals.py beside it). Promoted from the
merkle-dag research spike's `canon` (docs/merkle/spikes/vsv2/kernel_merkle.py on `merkle-dag-research`); the brief
is docs/merkle/lanes/MD-build-lanes-2026-10-19.md §MD-0, its evidence docs/merkle/merkle-dag-plan-2026-10-19.md (P§n).

Every sealed block carries the SHA-256 of its wire image at its own header's SHA (ExtCID v3 @32, eve.vs seal_block;
docs/extcid-v3-format.md §2.6): [tag][payload] at the payload's true size, every inner 64-B slot imaged by its
32-B SHA alone — the child's image, one of _slot_image's tiers: a sealed child's own SHA, a set root's XOR 0xEE..., a
scalar inline, a string's or keyword's SHA-256 of its canonical bytes — its head 0..31 never hashed (§2.4 E). Equal
content built any way must seal alike; unequal content apart. The rows:

  C1  maps, n in {200, 5000}, INT32, string and keyword keys: insert descending / shuffled, transient, value detour,
      single-key churn, dissoc detour, dissoc half, rebuild, defer-seal flag: root SHA SAME
      as the ascending build; one value differs / one key absent: DIFFERS
  C2  sets (a map root carrying KNC_FLAG_SET whose entries map each member to itself, program_runtime.vs $setof's
      shape): descending, shuffled, transient, a disj detour SAME; two controls DIFFER; the domain separation: the
      set's SHA equals the map's with the same entries while its image (what a parent's slot carries) is that SHA
      XOR 0xEE..., unequal to the map's
  C3  vectors, n in {200, 5000}: vec_conj_off, vec_transient / vec_push_mut_spill / vec_persistent, vec_conj_lin, a
      pop detour, an assoc detour, vec_slice of a longer vector, vec_concat, the defer-seal flag: root SHA SAME; two
      controls DIFFER
  C4  nested values: a map of maps, a map of vectors, a vector of maps, two insertion orders each; a control
  C5  an independent re-hash: every reachable sealed block of every tree above, recomputed here over its image at its
      header-derived true size (each slot as its 32-B image, its child image recomputed from the child), equals its
      stored SHA @32. Pins H1 (a short seal: nodes past
      4,096 B are counted, the count must be > 0; on the 64-B stride C1's 600-B-key map is what reaches it) and H4 (a stale digest after free + reuse: write chains whose
      superseded versions retire.vs frees, re-hashed at the reused addresses, the count of reused addresses > 0)
  C6  pins H2 and H3: a transient-built tree's root SHA equals the persistent build's (the S06 / transient rows);
      every slot carries its child's image @32 (the defer flag's slots 32 zero bytes, the seal folding the image) and,
      beside it, only §2.1's slot column (VERSION 3, the reserved bytes 20..21, 23, 28..31 zero, FLAGS ACTIVE and the
      seal-equality bits); sibling child images distinct
  C7  the wire image is the seal: for a 3-entry map, a 1,000-entry map (and a set, a vector, a nested value) the root
      key eve's src/eve/net/codec.cljc computes on the JVM (fixtures/merkle_codec.expected, written by `--jvm` through
      vs/test/eve-kernel/jvm_codec.clj) equals the kernel's image of the same value built kernel-side

Retirement is not touched (rule 12): H4's frees are retire.vs's own positional walk (retire_tree_diff_free, the
construction-intermediate free $setof and $zipmap_o call), nothing hash-pruned or deduped.

usage: kernel_merkle_canon.py <kernel.wasm> [--only C1,C2,...] [--jvm]   exit 0 iff every row PASS
  --jvm  first re-derives fixtures/merkle_codec.expected on the JVM (`clojure` in eve/)"""
import ctypes, gc, hashlib, importlib.util, os, random, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
spec = importlib.util.spec_from_file_location("kd", os.path.join(VS, "test", "xfail", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)
CODEC_EXPECTED = os.path.join(HERE, "fixtures", "merkle_codec.expected")

# ── the kernel's layout and type CIDs (eve.vs, hamt.vs, vec.vs; the CIDs as eve's src/eve/net/codec.cljc writes them) ─
T_MAP, T_BITMAP, T_COLLISION, T_VEC = 0xED, 0x01, 0x03, 0x12
MAP_ROOT_CID = bytes([0x99] * 8 + [0xCC] * 8)
VEC_ROOT_CID = bytes([0x55] * 8 + [0x66] * 8)
VEC_NODE_CID = bytes([0x77] * 8 + [0x88] * 8)
STR_CID = bytes.fromhex("329d9c9b9a999897aaaaaaaaaaaaaaaa")
TIER2 = {bytes.fromhex("eaeaeaeaeaeaeaeaeeeeeeeeeeeeeeee"): 0,    # nil
         bytes.fromhex("ababababababababc4c4c4c4c4c4c4c4"): 0,    # true
         bytes.fromhex("88888888888888889999999999999999"): 0,    # false
         bytes.fromhex("d1d0d0d0d0d0d0d01379116eb4d4d4d4"): 4,    # INT32
         bytes.fromhex("f6f6f6f6f6f6f6f65550413264626c20"): 8,    # a program DOUBLE (UPA2dbl)
         bytes.fromhex("f6f6f6f6f6f6f6f6555041326c6e6720"): 16}   # a program LONG (UPA2lng)
TK_CHLF = 0x63686C66
FLAT = {0x6B657977, 0x6269676E, 0x62646563, 0x7261746F, 0x6B776C66, TK_CHLF}   # keyw bign bdec rato kwlf chlf
TK_KWLF = 0x6B776C66
EE = bytes([0xEE] * 32)
Z = bytes(32)


def mem(k, off, n): return ctypes.string_at(k.base() + off, n)
def u8(k, off): return mem(k, off, 1)[0]
def u16(k, off): return int.from_bytes(mem(k, off, 2), "little")
def u32(k, off): return int.from_bytes(mem(k, off, 4), "little")
def put(k, off, data): ctypes.memmove(k.base() + off, data, len(data))
def le32(x): return (x & 0xFFFFFFFF).to_bytes(4, "little")
def sha(k, blk): return mem(k, blk + 32, 32)   # EXTCID_SHA_OFF (FORMAT.md §2.1)
def pop(x): return bin(x & 0xFFFFFFFF).count("1")
def xor(a, b): return bytes(p ^ q for p, q in zip(a, b))
def sha256(b): return hashlib.sha256(b).digest()
def asize(k, off):   # the block's class size, from its page's header (eve.vs eve_block_alloc_size)
    return u32(k, 65536 + (off - 65536) // 1048576 * 1048576 + 24)


# ── rows ──────────────────────────────────────────────────────────────────────────────────────────────────────────
ROWS = {"n": 0, "fail": 0}
FAMILY = {}
def row(fam, label, ok, detail=""):
    ROWS["n"] += 1; c = FAMILY.setdefault(fam, [0, 0]); c[0] += 1
    if not ok: ROWS["fail"] += 1; c[1] += 1
    print(("PASS " if ok else "FAIL ") + fam + " " + label + (f"  [{detail}]" if detail else ""), flush=True)
    return ok


# ── C5 / C6: the independent model of the seal ────────────────────────────────────────────────────────────────────
class Rehash:
    """re-hashes every sealed block reachable from a root from the bytes the seal is defined over, never reading a
    stored digest for anything but the comparison; one instance per snapshot of memory (its memo is by offset)"""
    def __init__(self, k, deferred=False):
        self.k, self.deferred = k, deferred
        self.memo, self.bad, self.slot_bad, self.notes = {}, [], [], []
        self.slots = self.zero_slots = self.big = self.h3_nodes = self.h3_bad = 0
        self.cut = 0   # bytes of the block being imaged that its image leaves out (32 a 64-B slot): its true size

    def image(self, c):
        """the 32-B image a parent's slot carries for block c (eve.vs _slot_image), its seal recomputed"""
        k = self.k
        if c < 65536: return bytes(16) + le32(c) + bytes(12)                           # tier 0
        if asize(k, c) >= 288 and k.ld(c + 16) == c and u8(k, c + 22) == 3 and k.ld(c + 24) & 1:   # tier 1 (v3 own header)
            tag, cid = u8(k, c + 256), mem(k, c, 16)
            if tag == T_MAP:
                s = self.map_root(c)
                if asize(k, c) >= 326 and cid == MAP_ROOT_CID and u8(k, c + 325) & 1: s = xor(s, EE)   # ROOT_FLAGS_OFF
                return s
            if tag in (T_BITMAP, T_COLLISION): return self.hamt_node(c)
            if tag == T_VEC and cid == VEC_ROOT_CID: return self.vec_root(c)
            if tag == T_VEC and cid == VEC_NODE_CID: return self.vec_node(c)
            self.bad.append((c, f"a sealed block this model has no layout for (tag {tag:#x}, CID {cid.hex()})"))
            return sha(k, c)
        cid = mem(k, c, 16)
        if cid in TIER2:                                                                   # tier 2
            n = TIER2[cid]; return cid + mem(k, c + 16, n) + bytes(16 - n)
        n = u32(k, c + 16)
        if cid == STR_CID: return sha256(mem(k, c, 20) + bytes(4) + mem(k, c + 24, n))   # tier 3
        tk = u32(k, c)
        if tk in FLAT:                                                                     # tier 3b
            w = mem(k, c + 20, 4) if tk == TK_CHLF else bytes(4)
            return sha256(mem(k, c, 4) + bytes(12) + mem(k, c + 16, 4) + w + mem(k, c + 24, n))
        self.notes.append((c, f"tier 4 (an identity image) for CID {cid.hex()}"))
        return cid + le32(c) + bytes(12)

    def slot(self, s, sibs=None):
        """the image bytes a seal folds for the 64-B slot at s (eve.vs _ser_slot: its 32-B image @32..63; FORMAT.md
        §2.6) — and C6 on what the slot stores (§2.1's slot column)"""
        k = self.k; inner = k.ld(s + 16); stored = mem(k, s, 64)
        if not inner: self.cut += 32; return stored[32:64]
        saved = self.cut; self.cut = 0; band = self.image(inner); self.cut = saved + 32; self.slots += 1
        if sibs is not None: sibs.append(band)
        got = stored[32:64]
        if self.deferred and got == Z: self.zero_slots += 1
        elif got != band: self.slot_bad.append((s, f"slot image {got.hex()[:16]} != child's {band.hex()[:16]}"))
        flags = int.from_bytes(stored[24:28], "little")
        if stored[20:22] != bytes(2) or stored[22] != 3 or stored[23] != 0 or stored[28:32] != bytes(4) \
                or not flags & 1 or flags & ~961 & 0xFFFFFFFF:
            self.slot_bad.append((s, f"slot bytes 20..31 {stored[20:32].hex()} are not §2.1's slot column (VERSION 3 @22, "
                                     f"FLAGS ACTIVE | the seal-equality bits, the rest zero): the slot carries layout"))
        # the slot's image: the child's 32-B image recomputed; the head 0..31 is never in it (§2.4 E)
        return band

    def sealed(self, b, img):
        """compare the recomputed digest of b's wire image with its stored SHA @32"""
        d = sha256(img)
        if d != sha(self.k, b): self.bad.append((b, f"stored {sha(self.k, b).hex()[:16]} != recomputed {d.hex()[:16]} over {len(img)} B"))
        if len(img) + self.cut > 4096: self.big += 1   # H1 is about the sealed range, the block's true size
        self.cut = 0
        self.memo[b] = d
        return d

    def map_root(self, b):
        if b in self.memo: return self.memo[b]
        return self.sealed(b, mem(self.k, b + 256, 5) + self.slot(b + 261))

    def hamt_node(self, b):
        if b in self.memo: return self.memo[b]
        k = self.k
        if u8(k, b + 256) == T_COLLISION:
            n = u8(k, b + 257); p = b + 293; parts = [mem(k, b + 256, 37)]
            for _ in range(n): p, part = self.kv(p); parts.append(part)
            return self.sealed(b, b"".join(parts))
        kvt, dbm, nbm = u16(k, b + 259), u32(k, b + 261), u32(k, b + 265)
        cc, dc = pop(nbm), pop(dbm)
        sibs, parts = [], [mem(k, b + 256, 13)]
        parts += [self.slot(b + 269 + i * 64, sibs) for i in range(cc)]
        parts.append(mem(k, b + 269 + cc * 64, dc * 16))
        p0 = p = b + 269 + cc * 64 + dc * 16
        for _ in range(dc): p, part = self.kv(p); parts.append(part)
        if p - p0 != kvt: self.bad.append((b, f"kv entries span {p - p0} B, kv_total says {kvt}"))
        if cc >= 2:
            self.h3_nodes += 1
            if len(set(sibs)) != len(sibs): self.h3_bad += 1
        return self.sealed(b, b"".join(parts))

    def kv(self, p):
        """one [klen][key][vlen][value] entry; a value that is a 64-B local reference is a slot (_ser_kv_values, by
        eve.vs _ser_is_local_ref: bytes 20..21 zero, VERSION 3 @22, byte 23 zero, FLAGS ACTIVE and the seal bits only,
        28..31 zero)"""
        k = self.k; kl = u32(k, p); v = p + 8 + kl; vl = u32(k, v - 4)
        head = mem(k, p, 8 + kl)
        if vl == 64 and mem(k, v + 20, 2) == bytes(2) and u8(k, v + 22) == 3 and u8(k, v + 23) == 0 \
                and u32(k, v + 24) & ~960 & 0xFFFFFFFF == 1 and mem(k, v + 28, 4) == bytes(4):
            return v + vl, head + self.slot(v)
        return v + vl, head + mem(k, v, vl)

    def vec_root(self, b):
        if b in self.memo: return self.memo[b]
        return self.sealed(b, mem(self.k, b + 256, 17) + self.slot(b + 273) + self.slot(b + 337))   # tail, trie (vec.vs)

    def vec_node(self, b):
        if b in self.memo: return self.memo[b]
        k = self.k; a = asize(k, b)
        cap = 32 if a < 265 + 64 else min(32, (a - 265) >> 6)        # eve.vs eve_vec_node_cap
        occ = cap
        while occ and u8(k, b + 265 + (occ - 1) * 64 + 22) == 0: occ -= 1   # an unoccupied slot: VERSION 0 (vec_node_occupied)
        return self.sealed(b, mem(k, b + 256, 9) + b"".join(self.slot(b + 265 + i * 64) for i in range(occ)))

    def walk(self, root):
        """re-hash everything under root; answers root's recomputed image"""
        return self.image(root)

    def reached(self): return set(self.memo)


AGG = {"big": 0, "h3_nodes": 0, "h3_bad": 0, "trees": 0}
def verify(fam, label, k, root, deferred=False):
    """the C5 and C6 rows for one tree"""
    r = Rehash(k, deferred); r.walk(root)
    AGG["big"] += r.big; AGG["h3_nodes"] += r.h3_nodes; AGG["h3_bad"] += r.h3_bad; AGG["trees"] += 1
    row("C5", f"{fam} {label}: {len(r.memo)} sealed blocks re-hash to their stored SHA", not r.bad,
        "; ".join(f"@{b}: {d}" for b, d in r.bad[:3]))
    what = (f"{r.zero_slots} of {r.slots} slots deferred (32 zero bytes), every other its child's image" if deferred
            else f"all {r.slots} slots carry their child's image")
    ok = not r.slot_bad and (not deferred or r.zero_slots > 0)
    row("C6", f"{fam} {label}: {what}", ok, "; ".join(f"@{s}: {d}" for s, d in r.slot_bad[:3]))
    for c, d in r.notes[:1]: print(f"INFO {fam} {label}: @{c} {d}")
    return r


# ── value builders (the program runtime's encodings: program_runtime.vs $k7tokey, $kw_mk; kmap.vs tks / tkn) ─────
def stage(k, data):
    b = k.f("alloc_block", k.f("size_to_class", max(len(data), 1))); assert b > 0, b
    put(k, b, data); return b
def leaf_key(k, text):   # [1][text]: a string's key, and a keyword's (its text with the colon: $kw_key)
    d = text.encode(); s = stage(k, d); r = k.f("tks", s, len(d)); k.f("free_block_off", s); return r
def num_key(k, i): return k.f("tkn", float(i))   # [0][f64]: a number's key ($k7tokey's INT32 arm)
def string(k, text):
    d = text.encode(); s = stage(k, d); r = k.f("string_create", s, len(d)); k.f("free_block_off", s); return r
def keyword(k, text):    # a program keyword ($kw_mk): 'kwlf' @0, zero @4..15, its byte count @16, zero @20, its text
    d = text.encode()
    return stage(k, le32(TK_KWLF) + bytes(12) + le32(len(d)) + bytes(4) + d)

class Fam:
    def __init__(self, name, key, val, alt): self.name, self.key, self.val, self.alt = name, key, val, alt
FAMS = {"int32": Fam("int32", lambda k, i: k.box(i), lambda k, i: k.box(i), lambda k, i: k.box(-1 - i)),
        "string": Fam("string", lambda k, i: leaf_key(k, f"k{i}"), lambda k, i: string(k, f"v{i}"),
                      lambda k, i: string(k, f"w{i}")),
        "keyword": Fam("keyword", lambda k, i: leaf_key(k, f":k{i}"), lambda k, i: keyword(k, f":v{i}"),
                       lambda k, i: keyword(k, f":w{i}"))}


def assoc(k, m, kb, vb): return k.f("hm_assoc_off", m, kb, vb)
def dissoc(k, m, kb): return k.f("hm_dissoc_off", m, kb)
def build(k, fam, ks, val=None):
    m = k.f("hm_create")
    for i in ks: m = assoc(k, m, fam.key(k, i), (val or fam.val)(k, i))
    return m
def transient_build(k, fam, ks, eid=7):
    t = k.f("hm_transient", k.f("hm_create"))
    for i in ks: t = k.f("hm_assoc_mut_off", t, fam.key(k, i), fam.val(k, i), eid)
    return k.f("hm_persistent", t, eid)


def canon_map(k, fam, n):
    """C1: one key family at one size (P§4.5's shapes)"""
    ks = list(range(n)); ref = build(k, fam, ks); R = sha(k, ref)
    tag = f"{fam.name} n={n}"
    print(f"INFO C1 {tag}: ascending build root SHA {R.hex()[:16]}")
    rnd = ks[:]; random.Random(1).shuffle(rnd)
    def detour():
        m = build(k, fam, range(2 * n))
        for i in range(n, 2 * n): m = dissoc(k, m, fam.key(k, i))
        return m
    def vdetour():
        m = ref
        for i in range(0, n, 7): m = assoc(k, assoc(k, m, fam.key(k, i), fam.alt(k, i)), fam.key(k, i), fam.val(k, i))
        return m
    def half():
        m = ref
        for i in range(0, n, 2): m = dissoc(k, m, fam.key(k, i))
        for i in range(0, n, 2): m = assoc(k, m, fam.key(k, i), fam.val(k, i))
        return m
    def rebuild():
        m = ref
        for i in ks: m = dissoc(k, m, fam.key(k, i))
        for i in ks: m = assoc(k, m, fam.key(k, i), fam.val(k, i))
        return m
    def deferred():
        k.f("eve_defer_seal_set", 1)
        try: return build(k, fam, ks)
        finally: k.f("eve_defer_seal_set", 0)
    rows = [("S02 insert descending", lambda: build(k, fam, reversed(ks)), {}),
            ("S03 insert shuffled", lambda: build(k, fam, rnd), {}),
            ("S06 transient (hm_transient / hm_assoc_mut_off / hm_persistent)", lambda: transient_build(k, fam, ks), {}),
            ("S08 value detour", vdetour, {}),
            ("S09 single-key churn", lambda: assoc(k, dissoc(k, ref, fam.key(k, 7)), fam.key(k, 7), fam.val(k, 7)), {}),
            ("S10 dissoc detour (+n keys, then dissoc)", detour, {}),
            ("S11 dissoc half, re-assoc", half, {}),
            ("S12 dissoc everything, rebuild", rebuild, {}),
            ("S15 built with eve_defer_seal_set 1", deferred, {"deferred": True})]
    verify(tag, "S01 insert ascending", k, ref)
    for label, f, how in rows:
        m = f()
        row("C1", f"{tag} {label}: count {k.f('hm_count', m)}, root SHA SAME", k.f("hm_count", m) == n and sha(k, m) == R,
            sha(k, m).hex()[:16])
        verify(tag, label, k, m, **how)
    for label, m in [("one value differs", assoc(k, ref, fam.key(k, n // 2), fam.alt(k, n // 2))),
                     ("one key absent", dissoc(k, ref, fam.key(k, n // 3)))]:
        row("C1", f"{tag} control, {label}: root SHA DIFFERS", sha(k, m) != R)


def c1(path):
    for n in (200, 5000):
        for fam in FAMS.values():
            k = kd.fresh(path); canon_map(k, fam, n); del k; gc.collect()
    # the keyword / string domains: {":a" 1} and {:a 1} (P§4.6) — a string leading with ':' keys as [1][0x03][text]
    # ($str_key's escape), the keyword as [1][text]
    k = kd.fresh(path)
    a = assoc(k, k.f("hm_create"), leaf_key(k, "\x03:a"), k.box(1)); b = assoc(k, k.f("hm_create"), leaf_key(k, ":a"), k.box(1))
    row("C1", "control, {\":a\" 1} vs {:a 1}: root SHA DIFFERS", sha(k, a) != sha(k, b))
    a = assoc(k, k.f("hm_create"), leaf_key(k, "k"), string(k, ":v")); b = assoc(k, k.f("hm_create"), leaf_key(k, "k"), keyword(k, ":v"))
    row("C1", "control, {\"k\" \":v\"} vs {\"k\" :v}: root SHA DIFFERS", sha(k, a) != sha(k, b))
    # H1's subject, a block whose sealed range passes 4,096 B: on the 64-B stride a 32-child node is ~2 KB, so the
    # corpus carries a map whose nodes hold long keys inline (hm_assoc_off, the producers' own build)
    k = kd.fresh(path); m = k.f("hm_create")
    for i in range(24): m = assoc(k, m, leaf_key(k, f"{i:03d}" + "x" * 597), string(k, f"v{i}"))
    verify("string", "24 keys of 600 B (H1's subject: nodes past 4,096 B)", k, m); del k; gc.collect()


# ── C2 sets ───────────────────────────────────────────────────────────────────────────────────────────────────────
def setof(k, ks, base=None):   # $setof: each member under its canonical key with itself as the value, then the flag
    m = base if base is not None else k.f("hm_create")
    for i in ks: m = assoc(k, m, num_key(k, i), k.box(i))
    k.f("hm_set_flag", m, 1); return m
def image_of(k, blk):          # the kernel's own image of blk (slot_store into a scratch 64-B slot: the image @32)
    s = k.f("alloc_block", k.f("size_to_class", 64)); k.f("slot_store", s, blk)
    r = mem(k, s + 32, 32); k.f("free_block_off", s); return r


def c2(path):
    for n in (200, 5000):
        k = kd.fresh(path); ks = list(range(n)); tag = f"n={n}"
        ref = setof(k, ks); R = sha(k, ref)
        verify("set " + tag, "ascending", k, ref)
        rnd = ks[:]; random.Random(2).shuffle(rnd)
        def detour():
            m = setof(k, range(2 * n)); m2 = m
            for i in range(n, 2 * n): m2 = dissoc(k, m2, num_key(k, i))
            k.f("hm_set_flag", m2, 1); return m2
        def transient():
            t = k.f("hm_transient", k.f("hm_create"))
            for i in ks: t = k.f("hm_assoc_mut_off", t, num_key(k, i), k.box(i), 7)
            m = k.f("hm_persistent", t, 7); k.f("hm_set_flag", m, 1); return m
        for label, f in [("descending", lambda: setof(k, reversed(ks))), ("shuffled", lambda: setof(k, rnd)),
                         ("transient (hm_transient / hm_assoc_mut_off / hm_persistent)", transient),
                         ("disj detour (+n members, then disj)", detour)]:
            m = f()
            row("C2", f"set {tag} {label}: flag set, root SHA SAME", u8(k, m + 325) & 1 == 1 and sha(k, m) == R)
            verify("set " + tag, label, k, m)
        for label, m in [("one member differs", setof(k, [n + 7 if i == n // 2 else i for i in ks])),
                         ("one member absent", setof(k, [i for i in ks if i != n // 3]))]:
            row("C2", f"set {tag} control, {label}: root SHA DIFFERS", sha(k, m) != R)
        # the domain separation (eve.vs:4541-4557): the map with the same entries
        mp = build(k, FAMS["int32"], [])
        for i in ks: mp = assoc(k, mp, num_key(k, i), k.box(i))
        si, mi = image_of(k, ref), image_of(k, mp)
        row("C2", f"set {tag} domain: the set's SHA equals the map's with the same entries", sha(k, ref) == sha(k, mp))
        row("C2", f"set {tag} domain: the set's image is its SHA XOR 0xEE..., the map's its SHA, so they differ",
            si == xor(sha(k, ref), EE) and mi == sha(k, mp) and si != mi, f"set {si.hex()[:16]} map {mi.hex()[:16]}")
        v = k.f("vec_conj_off", k.f("vec_conj_off", k.f("vec_create"), ref), mp)
        leaf = k.ld(v + 273 + 16)
        row("C2", f"set {tag} domain: a parent's slots carry the two images (a vector [set map])",
            mem(k, leaf + 265 + 32, 32) == si and mem(k, leaf + 265 + 64 + 32, 32) == mi)
        pa = assoc(k, k.f("hm_create"), num_key(k, 0), ref); pb = assoc(k, k.f("hm_create"), num_key(k, 0), mp)
        row("C2", f"set {tag} domain: {{0 set}} and {{0 map}} seal apart", sha(k, pa) != sha(k, pb))
        verify("set " + tag, "{0 set}", k, pa)
        del k; gc.collect()


# ── C3 vectors ────────────────────────────────────────────────────────────────────────────────────────────────────
def vconj(k, xs, v=None):
    v = v if v is not None else k.f("vec_create")
    for x in xs: v = k.f("vec_conj_off", v, k.box(x))
    return v
def vx(k, val):   # an element's 64-B slot source (vec_transient.vs ABI): what hamt.vs write_extcid_local stages
    s = k.f("alloc_block", k.f("size_to_class", 64)); assert s > 0
    k.f("slot_store", s, val); return s
def vassoc(k, v, i, val):   # vec_assoc_n takes the element's ExtCID source, as vec_conj does
    s = vx(k, val); r = k.f("vec_assoc_n", v, i, s); k.f("free_block_off", s); return r
def vtransient(k, xs):
    """(persistent! (reduce conj! (transient []) xs)): vec_push_mut_spill in place; its -4 (a full tail over a non-empty
    trie, the documented boundary) falls back to the persistent conj and a new transient of the result"""
    t = k.f("vec_transient", 0)
    for x in xs:
        b = k.box(x); s = vx(k, b); r = k.f("vec_push_mut_spill", t, s)
        if r == -4: t = k.f("vec_transient_of", k.f("vec_conj_off", k.f("vec_persistent", t), b), 0)
        else: assert r > 0, r; t = r
        k.f("free_block_off", s)
    return k.f("vec_persistent", t)


def c3(path):
    for n in (200, 5000):
        k = kd.fresh(path); xs = list(range(n)); tag = f"n={n}"
        ref = vconj(k, xs); R = sha(k, ref)
        print(f"INFO C3 vector {tag}: vec_conj_off build root SHA {R.hex()[:16]}")
        verify("vector " + tag, "vec_conj_off", k, ref)
        def lin():
            v = k.f("vec_create")
            for x in xs: v = k.f("vec_conj_lin", v, k.box(x))
            return v
        def popd():
            v = vconj(k, range(n + 100))
            for _ in range(100): v = k.f("vec_pop", v)
            return v
        def assocd():
            v = ref
            for i in range(0, n, 7): v = vassoc(k, vassoc(k, v, i, k.box(-1)), i, k.box(i))
            return v
        def deferred():
            k.f("eve_defer_seal_set", 1)
            try: return vconj(k, xs)
            finally: k.f("eve_defer_seal_set", 0)
        rows = [("vec_transient / vec_push_mut_spill / vec_persistent", lambda: vtransient(k, xs), {}),
                ("vec_conj_lin (the linear conj, in place)", lin, {}),
                ("pop detour (+100, vec_pop 100)", popd, {}),
                ("assoc detour (vec_assoc_n to -1 and back, every 7th)", assocd, {}),
                ("vec_slice [50, 50+n) of a vector of n+100", lambda: k.f("vec_slice", vconj(k, range(-50, n + 50)), 50, 50 + n), {}),
                ("vec_concat of [0, n/2) and [n/2, n)", lambda: k.f("vec_concat", vconj(k, range(n // 2)), vconj(k, range(n // 2, n))), {}),
                ("built with eve_defer_seal_set 1", deferred, {"deferred": True})]
        for label, f, how in rows:
            v = f()
            row("C3", f"vector {tag} {label}: count {k.f('vec_count', v)}, root SHA SAME",
                k.f("vec_count", v) == n and sha(k, v) == R, sha(k, v).hex()[:16])
            verify("vector " + tag, label, k, v, **how)
        for label, v in [("one element differs", vassoc(k, ref, n // 2, k.box(-5))), ("one shorter", k.f("vec_pop", ref))]:
            row("C3", f"vector {tag} control, {label}: root SHA DIFFERS", sha(k, v) != R)
        del k; gc.collect()


# ── C4 nested values ──────────────────────────────────────────────────────────────────────────────────────────────
def c4(path):
    k = kd.fresh(path); n = 200; I = FAMS["int32"]
    def inner_map(i, order): return build(k, I, order, val=lambda k, j: k.box(i + j))
    def outer(order, val):
        m = k.f("hm_create")
        for i in order: m = assoc(k, m, k.box(i), val(i))
        return m
    cases = [("a map of maps {i {0 i, 1 i+1}}", lambda: outer(range(n), lambda i: inner_map(i, [0, 1])),
              lambda: outer(reversed(range(n)), lambda i: inner_map(i, [1, 0]))),
             ("a map of vectors {i [i i+1]}", lambda: outer(range(n), lambda i: vconj(k, [i, i + 1])),
              lambda: outer(reversed(range(n)), lambda i: vtransient(k, [i, i + 1]))),
             ("a vector of maps [{0 i, 1 i+1}]", lambda: vconj_blocks(k, [inner_map(i, [0, 1]) for i in range(n)]),
              lambda: vconj_blocks(k, [inner_map(i, [1, 0]) for i in range(n)])),
             ("a map of maps of vectors {i {0 [i]}}", lambda: outer(range(n), lambda i: assoc(k, k.f("hm_create"), k.box(0), vconj(k, [i]))),
              lambda: outer(reversed(range(n)), lambda i: assoc(k, k.f("hm_create"), k.box(0), vtransient(k, [i]))))]
    for label, fa, fb in cases:
        a, b = fa(), fb()
        row("C4", f"{label}, two insertion orders: root SHA SAME", sha(k, a) == sha(k, b))
        verify("nested", label + " (first order)", k, a); verify("nested", label + " (second order)", k, b)
    a = outer(range(n), lambda i: inner_map(i, [0, 1]))
    c = outer(range(n), lambda i: inner_map(i if i != 77 else -77, [0, 1]))
    row("C4", "control, one inner value differs: root SHA DIFFERS", sha(k, a) != sha(k, c))
def vconj_blocks(k, blocks):
    v = k.f("vec_create")
    for b in blocks: v = k.f("vec_conj_off", v, b)
    return v


# ── C5's H4 pin: free + reuse ─────────────────────────────────────────────────────────────────────────────────────
def h4(path):
    """write chains whose superseded versions retire.vs's walk frees at once (retire_tree_diff_free); every version is
    re-hashed where it now sits, so a node built at a freed address must carry its own digest, never the freed one's"""
    for kind in ("map", "vector"):
        k = kd.fresh(path); rng = random.Random(4); n = 200
        cur = build(k, FAMS["int32"], range(n)) if kind == "map" else vconj(k, range(n))
        R0 = sha(k, cur); orig = {}
        freed, reused, versions, bad = set(), set(), 0, []
        def reach(v):
            r = Rehash(k); r.walk(v)
            if r.bad: bad.append((versions, r.bad[0]))
            return r.reached()
        def advance(chain):   # re-hash each new version where it sits, then free each superseded one (old, new)
            nonlocal reused, freed, versions
            sets = [reach(v) for v in chain]
            for s in sets[1:]: reused |= s & freed
            for j in range(len(chain) - 1):
                k.f("retire_tree_diff_free", chain[j], chain[j + 1]); freed |= sets[j] - sets[j + 1]
            versions += len(chain) - 1
            return chain[-1]
        for w in range(120):
            if kind == "map":
                i = rng.randrange(n); orig.setdefault(i, i)
                cur = advance([cur, assoc(k, cur, k.box(i), k.box(100000 + w))])
            elif w % 3 == 0:   # pop, then conj: the tail leaf's kept SHA stream at a reused address (eve.vs VEC_LH_*)
                orig.setdefault(n - 1, n - 1); mid = k.f("vec_pop", cur)
                cur = advance([cur, mid, k.f("vec_conj_off", mid, k.box(100000 + w))])
            else:
                i = rng.randrange(n); orig.setdefault(i, i)
                cur = advance([cur, vassoc(k, cur, i, k.box(100000 + w))])
        for i, v in orig.items():   # back to the original content, at whatever addresses the allocator hands out
            cur = advance([cur, assoc(k, cur, k.box(i), k.box(v)) if kind == "map" else vassoc(k, cur, i, k.box(v))])
        row("C5", f"H4 {kind}: {versions} writes, each superseded version freed by retire_tree_diff_free; "
                  f"{len(reused)} sealed blocks re-hashed at freed addresses, every one its own digest",
            not bad and len(reused) > 0, "; ".join(str(b) for b in bad[:3]))
        row("C5", f"H4 {kind}: the original content rebuilt over reused addresses seals as it first did", sha(k, cur) == R0)
        del k; gc.collect()


# ── C7: the wire image is the seal ────────────────────────────────────────────────────────────────────────────────
class Kw:
    def __init__(self, name): self.name = name
    def __hash__(self): return hash(("kw", self.name))
    def __eq__(self, o): return isinstance(o, Kw) and o.name == self.name
CASES = [{Kw("a"): 1, "b": "x", 2: Kw("c")},                                # the brief's 3-entry map
         {i: i for i in range(1000)},                                       # the brief's 1,000-entry map
         frozenset({1, 2, 3}),
         list(range(100)),
         {Kw("m"): {"k": [1, 2]}, Kw("s"): frozenset({Kw("x")}), "v": [{0: "z"}]}]
def edn(v):
    if isinstance(v, bool) or v is None: raise ValueError(v)
    if isinstance(v, int): return str(v)
    if isinstance(v, str): return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(v, Kw): return ":" + v.name
    if isinstance(v, dict): return "{" + " ".join(edn(a) + " " + edn(b) for a, b in v.items()) + "}"
    if isinstance(v, frozenset): return "#{" + " ".join(edn(x) for x in sorted(v, key=edn)) + "}"
    if isinstance(v, list): return "[" + " ".join(edn(x) for x in v) + "]"
    raise ValueError(v)
def kkey(k, x):
    if isinstance(x, int): return num_key(k, x)
    if isinstance(x, str): return leaf_key(k, x)
    if isinstance(x, Kw): return leaf_key(k, ":" + x.name)
    raise ValueError(x)
def kval(k, x):
    if isinstance(x, int): return k.box(x)
    if isinstance(x, str): return string(k, x)
    if isinstance(x, Kw): return keyword(k, ":" + x.name)
    if isinstance(x, list): return vconj_blocks(k, [kval(k, y) for y in x])
    if isinstance(x, dict):
        m = k.f("hm_create")
        for a, b in x.items(): m = assoc(k, m, kkey(k, a), kval(k, b))
        return m
    if isinstance(x, frozenset):
        m = k.f("hm_create")
        for a in x: m = assoc(k, m, kkey(k, a), kval(k, a))
        k.f("hm_set_flag", m, 1); return m
    raise ValueError(x)


def jvm_expected():
    lines = "".join(edn(c) + "\n" for c in CASES)
    eve = os.path.join(VS, "..", "eve")
    p = subprocess.run(["clojure", "-M", os.path.join(VS, "test", "eve-kernel", "jvm_codec.clj")], cwd=eve,
                       input=lines.encode(), capture_output=True, timeout=600)
    out = [l for l in p.stdout.decode().splitlines() if l and not l.startswith("Picked up")]
    if p.returncode or len(out) != len(CASES): sys.exit(f"jvm_codec.clj failed (rc {p.returncode}): {p.stderr.decode()[-2000:]}")
    with open(CODEC_EXPECTED, "w") as f:
        f.write(";; eve.net.codec/encode on the JVM: `<case> => <root key hex> <block count>` -- written by\n"
                ";; kernel_merkle_canon.py --jvm (vs/test/eve-kernel/jvm_codec.clj); read by its C7 rows\n")
        f.write("\n".join(out) + "\n")
    print(f"INFO C7: {CODEC_EXPECTED} re-derived on the JVM ({len(out)} cases)")


def c7(path):
    exp = {}
    for l in open(CODEC_EXPECTED):
        if l.startswith(";;") or " => " not in l: continue
        case, ans = l.rstrip("\n").rsplit(" => ", 1); exp[case] = ans.split()
    k = kd.fresh(path)
    for c in CASES:
        e = edn(c); name = e if len(e) <= 48 else e[:45] + "..."
        if e not in exp:
            row("C7", f"{name}: the JVM's root key is in the fixture", False, "re-derive it: --jvm"); continue
        v = kval(k, c); img = image_of(k, v)
        r = Rehash(k); mine = r.walk(v)
        ok = img.hex() == exp[e][0] and mine == img and not r.bad
        row("C7", f"{name}: codec.cljc's root key on the JVM equals the kernel's image of it", ok,
            f"JVM {exp[e][0][:16]} kernel {img.hex()[:16]} model {mine.hex()[:16]} ({len(r.memo)} sealed blocks)")


def main():
    args = sys.argv[1:]
    path = args[0] if args and not args[0].startswith("--") else os.path.join(VS, "src", "vs", "kernel", "wasm", "kernel.wasm")
    only = None
    if "--only" in args: only = set(args[args.index("--only") + 1].split(","))
    if "--jvm" in args: jvm_expected()
    t0 = time.perf_counter()
    for name, f in [("C1", c1), ("C2", c2), ("C3", c3), ("C4", c4), ("H4", h4), ("C7", c7)]:
        if only and name not in only: continue
        t = time.perf_counter(); f(path); print(f"INFO {name} rows done in {time.perf_counter() - t:.1f} s", flush=True)
    if not only or only & {"C1", "C2", "C3", "C4"}:
        row("C5", f"H1: {AGG['big']} sealed blocks whose sealed range is past 4,096 B re-hashed at their true size (VSv1 "
                  f"sealed one byte of them)",
            AGG["big"] > 0)
        row("C6", f"H3: {AGG['h3_nodes']} HAMT nodes with >= 2 children carry pairwise distinct child images "
                  f"(VSv1 read one constant)", AGG["h3_nodes"] > 0 and AGG["h3_bad"] == 0, f"{AGG['h3_bad']} nodes repeat one")
    dt = time.perf_counter() - t0
    fams = ", ".join(f"{f} {c[0] - c[1]}/{c[0]}" for f, c in sorted(FAMILY.items()))
    print(f"KERNEL-MERKLE-CANON: {'PASS' if ROWS['fail'] == 0 else 'FAIL'} {ROWS['n'] - ROWS['fail']}/{ROWS['n']} rows "
          f"({fams}); {AGG['trees']} trees re-hashed; {dt:.1f} s")
    sys.exit(0 if ROWS["fail"] == 0 else 1)


if __name__ == "__main__":
    main()
