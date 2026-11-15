#!/usr/bin/env python3
"""ExtCID v3 — R-A5.2's row (IMPL-PLAN.md §5 A5): the eve wire carries 64-byte cores. Tooling, not product code:
python3 -I over kernel.wasm, two worlds through v3_layout.py's loader (each its own engine and shared memory — they
share no byte; what crosses is bytes this script carries, as a page store or a socket would).

The value V = {:k :kw, "s" "str", :f 1.5, :n {:v [1 2]}} — a keyword, a string, a float and a nested map holding a
vector — is built in world A. What leaves A: the Ref (the root's slot, written by the kernel's slot writer
slot_store_root into a 64-byte block: its page CID, INNER_OFFSET, VERSION, FLAGS and SHA) and every claimed region as
base64 page text (eve_page_b64_chunk). World B claims regions of its own first (so the pages land at other bases),
adopts the pages (eve_page_adopt_b64) and resolves the Ref (eve_slot_resolve).

  WIRE-REF   the Ref is 64 bytes and holds §2.1's slot column against the root's own header (v3_layout.slot_ok)
  WIRE-SER   the eve wire codec's form of the root (serialize_value_size / _write) is one 64-byte core naming the root:
             INNER_OFFSET the root, VERSION 3, the root's SHA
  WIRE-SHA   the resolved root's own SHA in B equals the root's SHA in A, and equals the SHA of V built afresh in B
  WIRE-EQ    eve_val_eq(resolved root, V built in B) = 1; eve_val_eq(resolved root, V with :f 2.5 built in B) = 0

usage: python3 -I kernel_v3_wire.py [<kernel.wasm>]     (default v3_layout.KERNEL_WASM; V3_KERNEL overrides)
prints one PASS / FAIL line per row, then `WIRE PASS` iff every row passed (exit 0), else `WIRE FAIL` (exit 1)"""
import importlib.util, os, struct, sys

_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(os.path.dirname(os.path.abspath(__file__)), "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)

HEADER, REGION = 65536, 1048576          # the slab's first region base and the region size (alloc.vs)
PAGE_MAGIC = 1346455365                 # 'PAGE' at a region's +0; its page CID at +4..19 (alloc.vs page header v2)
FLOAT64_CID = bytes([0xF6] * 8 + [0xF4] * 8)   # runtime_box_f64's CID; the double @+16 (kernel_merkle_eq.py dbl)
TK_KWLF = 0x6b776c66                    # a program keyword's typekey: the i32 'kwlf' @+0 (program_runtime.vs $kw_mk; eve.vs
                                        # _slot_flat_kind) — the byte-reversed 0x666c776b is no keyword: tier 4, by offset
CHUNK = 6144                            # bytes a b64 chunk carries (a multiple of 3: the texts concatenate)
STAGE = 2048 * 65536 - 2 * REGION       # where B stages a page's text: past every region this short run claims (exp4)

ROWS = {"n": 0, "fail": 0}
def row(name, ok, detail=""):
    ROWS["n"] += 1
    if not ok: ROWS["fail"] += 1
    print(("PASS " if ok else "FAIL ") + name + (f"  [{detail}]" if detail else ""), flush=True)
    return ok

# ── V, built through the kernel's own builders (kernel_merkle_canon.py's value builders) ───────────────────────────────
def stage(k, data):
    b = k.f("alloc_block", k.f("size_to_class", max(len(data), 1))); assert b > 0, b
    k.write(b, data); return b
def key(k, text):                       # a map key leaf [1][text] (kmap.vs tks): a string's, a keyword's with its colon
    d = text.encode(); s = stage(k, d); r = k.f("tks", s, len(d)); k.f("free_block_off", s); return r
def string(k, text):
    d = text.encode(); s = stage(k, d); r = k.f("string_create", s, len(d)); k.f("free_block_off", s); return r
def keyword(k, text):                   # 'kwlf' @0, zero @4..15, its byte count @16, zero @20, its text @24
    d = text.encode(); return stage(k, struct.pack("<I", TK_KWLF) + bytes(12) + struct.pack("<I", len(d)) + bytes(4) + d)
def dbl(k, x):
    b = k.f("alloc_block", 3); assert b > 0, b
    k.write(b, FLOAT64_CID + struct.pack("<d", x) + bytes(8)); return b
def box(k, v):                          # an INT32 box block (kernel_direct.py's)
    b = k.f("alloc_block", 3); assert b > 0, b
    k.f("eve_int32_cid", b); k.st(b + 16, v); return b
def value(k, f=1.5):
    v = k.f("vec_create")
    for i in (1, 2): v = k.f("vec_conj_off", v, box(k, i))
    inner = k.f("hm_assoc_off", k.f("hm_create"), key(k, ":v"), v)
    m = k.f("hm_create")
    for kb, vb in ((key(k, ":k"), keyword(k, ":kw")), (key(k, "s"), string(k, "str")), (key(k, ":f"), dbl(k, f)),
                   (key(k, ":n"), inner)):
        m = k.f("hm_assoc_off", m, kb, vb); assert m > 0, m
    return m

# ── the transport ─────────────────────────────────────────────────────────────────────────────────────────────────────
def pages(k):
    """[(cid bytes, base64 text)] of every region the slab has claimed and headed"""
    out, dst = [], k.f("alloc_block", 14)
    assert dst > 0, dst
    for i in range(k.ld(0)):            # REGION_CTR at cell 0: the regions claimed
        base = HEADER + i * REGION
        if k.ld(base) != PAGE_MAGIC: continue
        parts = []
        for fr in range(0, REGION, CHUNK):
            m = k.f("eve_page_b64_chunk", base, fr, min(CHUNK, REGION - fr), dst); assert m >= 0, m
            parts.append(k.read(dst, m))
        out.append((k.read(base + 4, 16), b"".join(parts)))
    k.f("free_block_off", dst)
    return out

def adopt(k, pgs):
    stage_at = STAGE
    got = []
    for cid, text in pgs:
        k.write(stage_at - 64, cid); k.write(stage_at, text)
        got.append(k.f("eve_page_adopt_b64", stage_at, len(text), stage_at - 64))
    return got

def main():
    path = sys.argv[1] if len(sys.argv) > 1 else L.KERNEL_WASM
    A = L.world(path)
    for need in ("slot_store_root", "eve_slot_resolve", "eve_page_b64_chunk", "eve_page_adopt_b64", "eve_val_eq",
                 "serialize_value_size", "serialize_value_write"):
        if not A.has(need):
            row("EXPORTS", False, f"{path} exports no {need} (a v3 kernel is A0's merged build)")
            print("WIRE FAIL"); sys.exit(1)
    # world A: V, its Ref, its pages
    root = value(A)
    a_own = A.own(root)
    ref_blk = A.f("alloc_block", 4); assert ref_blk > 0, ref_blk       # 64 B: one slot
    A.f("slot_store_root", ref_blk, root)
    ref = A.read(ref_blk, L.EXTCID_CORE)
    s = L.core(ref)
    bad = L.slot_ok(s, a_own, root) + L.core_ok(a_own, root) + L.ext_ok(a_own)
    row("WIRE-REF", len(ref) == L.EXTCID_CORE and not bad and not s["sha"] == bytes(L.EXTCID_SHA_SIZE),
        f"{len(ref)} B; " + ("; ".join(bad) if bad else "§2.1 holds") + f"; sha {s['sha'].hex()[:16]}")
    n = A.f("serialize_value_size", root)
    ser_ok, detail = False, f"size {n}"
    if n == L.EXTCID_CORE:
        dst = A.f("alloc_block", 4); w = A.f("serialize_value_write", root, dst); c = L.core(A.read(dst, L.EXTCID_CORE))
        ser_ok = w == n and c["inner"] == root and c["version"] == L.EXTCID_VERSION and c["sha"] == a_own["sha"]
        detail = f"size {n}, wrote {w}, inner {c['inner']} (root {root}), version {c['version']}"
    row("WIRE-SER", ser_ok, detail)
    pgs = pages(A)
    # world B: its own regions first, then the pages, then the Ref
    B = L.world(path)
    for _ in range(3): B.f("claim_region")
    adopted = adopt(B, pgs)
    slot_b = B.f("alloc_block", 4); B.write(slot_b, ref)
    local = B.f("eve_slot_resolve", slot_b)
    fresh_b = value(B)
    sha_ok = local > 0 and a_own["sha"] != bytes(L.EXTCID_SHA_SIZE) and B.sha(local) == a_own["sha"] == B.sha(fresh_b)
    row("WIRE-SHA", sha_ok, f"{len(pgs)} pages adopted {sum(1 for r in adopted if r > 0)}/{len(adopted)}; resolved -> {local}; "
                            f"A {a_own['sha'].hex()[:16]} B-resolved {B.sha(local).hex()[:16] if local > 0 else '-'} "
                            f"B-built {B.sha(fresh_b).hex()[:16]}")
    other_b = value(B, 2.5)
    eq1 = B.f("eve_val_eq", local, fresh_b) if local > 0 else None
    eq0 = B.f("eve_val_eq", local, other_b) if local > 0 else None
    row("WIRE-EQ", eq1 == 1 and eq0 == 0, f"= V {eq1}; = V' (:f 2.5) {eq0}")
    ok = ROWS["fail"] == 0
    print(f"WIRE {'PASS' if ok else 'FAIL'} {ROWS['n'] - ROWS['fail']}/{ROWS['n']} rows")
    sys.exit(0 if ok else 1)

if __name__ == "__main__":
    main()
