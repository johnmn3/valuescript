#!/usr/bin/env python3
"""ExtCID v3 the kernel-direct rows (R-A2.1, R-A2.2, R-A2.3, R-A2.6) over
attest.vs's exports: seal_block_attested, root_stamp, eve_hdr_ext, eve_hdr_flags, eve_seal_verify. Tooling, not product
code: python3 -I, the published `wasmtime` package, through A5's harness vs/test/core-census/v3_layout.py (every offset,
width and bit read by its extcid.vs name — this file writes no layout number).

  ATTEST  world 1: a record (a map root) attested with HAS_GROUP | HAS_PRINCIPAL → 0; its bytes 64..191 are the ctx;
          FLAGS carries EXT | ATTESTED | HAS_EPOCH | HAS_SPEC_ID | HAS_GROUP | HAS_PRINCIPAL and not HAS_PREV; its SHA
          differs from the unattested twin's; eve_seal_verify 1; a second attest → -1 with the band, FLAGS and SHA
          unchanged; eve_hdr_ext answers 1 and copies 64..255; the twin's eve_hdr_ext answers 0 (EXT clear, G);
          invariant H in `=`: eve_seal_eq / eve_val_eq of equal entries attested in epochs 3 and 4 → 0 (both modes),
          of the same band → 1.
  STAMP   world 1: an atom root stamped (prev = the record's digest, epoch 5) → 0; its SHA unchanged and eve_seal_eq
          against its unstamped twin 1 (F, H); FLAGS EXT | HAS_EPOCH | HAS_SPEC_ID | HAS_PREV, not ATTESTED; the fields
          at their offsets; eve_seal_verify 1; attest on the stamped root → -1; stamp on the attested record → -1; a
          string block → -2 from both; a mask carrying HAS_PREV → -3; a genesis stamp (prev 0) → PREV_ROOT zero.
  ATTEST-X  world 2 — its own engine and memory, sharing nothing — adopts world 1's pages byte for byte at the same
          addresses (the warm start's page map), then reads the record's band with eve_hdr_ext (equal to world 1's),
          FLAGS with eve_hdr_flags, and eve_seal_verify agrees: 1 for the record and the root; each of the record's 128
          attested bytes flipped → 0, restored → 1; a byte of the root's EPOCH or PREV_ROOT flipped → still 1 (a root's
          stamp is outside its digest, F).

usage: python3 -I kernel_attestation.py [<kernel.wasm>]     (or V3_KERNEL=<kernel.wasm>)
exit 0 and `ATTEST-X PASS` iff every row PASS"""
import ctypes, importlib.util, os, sys

_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(os.path.dirname(os.path.abspath(__file__)), "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)

ROWS = {"n": 0, "fail": 0}
def row(fam, label, ok, detail=""):
    ROWS["n"] += 1
    if not ok: ROWS["fail"] += 1
    print(f"{'PASS' if ok else 'FAIL'} {fam:8s} {label}{(' — ' + detail) if (detail and not ok) else ''}")

EXPORTS = ["seal_block_attested", "root_stamp", "eve_hdr_ext", "eve_hdr_flags", "eve_seal_verify"]
X = L.EXTCID_OWN - L.EXTCID_EXT_OFF          # the extension's width, by name

def scratch(k, data):
    s = k.f("alloc_block", k.f("size_to_class", max(len(data), 1))); assert s > 0
    k.write(s, data); return s

def string(k, text):
    d = text.encode(); s = scratch(k, d)
    r = k.f("string_create", s, len(d)); k.f("free_block_off", s); return r

def record(k, pairs):
    m = k.f("hm_create")
    for a, b in pairs: m = k.f("hm_assoc_off", m, string(k, a), string(k, b))
    return m

def band(k, b): return k.read(b + L.EXTCID_ATTEST_OFF, L.EXTCID_ATTEST_SIZE)
def ext(k, b): return k.read(b + L.EXTCID_EXT_OFF, X)

def hdr_ext(k, b):
    d = k.f("alloc_block", k.f("size_to_class", X)); assert d > 0
    r = k.f("eve_hdr_ext", b, d); got = k.read(d, X); k.f("free_block_off", d); return r, got

EPOCH = 3
SPEC = bytes(range(0x40, 0x40 + L.EXTCID_SPEC_ID_SIZE))
GROUP = bytes([0x11]) * L.EXTCID_GROUP_SIZE
PRINCIPAL = bytes([0x22]) * L.EXTCID_PRINCIPAL_SIZE
EVALUATOR = bytes([0xE7]) * L.EXTCID_EVALUATOR_SIZE

def ctx_bytes(epoch):
    e = epoch.to_bytes(L.EXTCID_EPOCH_SIZE, "little")
    c = e + SPEC + GROUP + PRINCIPAL + EVALUATOR
    assert len(c) == L.EXTCID_ATTEST_SIZE
    return c

F = lambda *names: sum(getattr(L, "EXTCID_F_" + n) for n in names)

def world1(path):
    k = L.fresh(path)
    missing = [n for n in EXPORTS if not k.has(n)]
    row("ATTEST", "the five attest.vs exports are in the kernel", not missing, f"missing {missing}")
    if missing: return None
    pairs = [("text", "hello, room"), ("author", "alice")]
    m, twin = record(k, pairs), record(k, pairs)
    row("ATTEST", "the record and its twin seal alike before the attest", k.sha(m) == k.sha(twin))
    c = scratch(k, ctx_bytes(EPOCH))
    r = k.f("seal_block_attested", m, c, F("HAS_GROUP", "HAS_PRINCIPAL"))
    row("ATTEST", "seal_block_attested → 0", r == 0, f"got {r}")
    row("ATTEST", "bytes 64..191 are EPOCH ‖ SPEC_ID ‖ GROUP_ROOT ‖ PRINCIPAL_COMMIT ‖ EVALUATOR", band(k, m) == ctx_bytes(EPOCH))
    want = F("EXT", "ATTESTED", "HAS_EPOCH", "HAS_SPEC_ID", "HAS_GROUP", "HAS_PRINCIPAL")
    fl = k.f("eve_hdr_flags", m) & 0xFFFFFFFF
    row("ATTEST", "FLAGS: EXT | ATTESTED | HAS_EPOCH | HAS_SPEC_ID | HAS_GROUP | HAS_PRINCIPAL, not HAS_PREV",
        fl & want == want and not fl & L.EXTCID_F_HAS_PREV and fl == k.flags(m), f"flags {fl:#x}")
    row("ATTEST", "the attested SHA differs from the unattested twin's", k.sha(m) != k.sha(twin))
    row("ATTEST", "eve_seal_verify(record) → 1, (twin) → 1", k.f("eve_seal_verify", m) == 1 and k.f("eve_seal_verify", twin) == 1)
    before = (band(k, m), k.sha(m), k.flags(m))
    c2 = scratch(k, ctx_bytes(EPOCH + 6))
    r2 = k.f("seal_block_attested", m, c2, F("HAS_PRINCIPAL"))
    row("ATTEST", "a second attest → -1, band, SHA and FLAGS unchanged", r2 == -1 and (band(k, m), k.sha(m), k.flags(m)) == before, f"got {r2}")
    re, got = hdr_ext(k, m)
    row("ATTEST", "eve_hdr_ext(record) → 1 and own bytes 64..255", re == 1 and got == ext(k, m))
    re0, got0 = hdr_ext(k, twin)
    row("ATTEST", "eve_hdr_ext(twin) → 0, its extension zero (G)", re0 == 0 and got0 == bytes(X), f"answer {re0}")
    # invariant H in `=` (A0's ruling 2026-10-23, A1's eve_seal_eq / eve_val_eq): equal entries attested in two
    # epochs are two messages in both modes; the same band is one
    m4, m3b = record(k, pairs), record(k, pairs)
    c4 = scratch(k, ctx_bytes(EPOCH + 1))
    k.f("seal_block_attested", m4, c4, F("HAS_GROUP", "HAS_PRINCIPAL"))
    k.f("seal_block_attested", m3b, c, F("HAS_GROUP", "HAS_PRINCIPAL"))
    if k.has("eve_seal_eq"):
        row("ATTEST", "eve_seal_eq(epoch 3, epoch 4, neg) → 0 for neg 0 and 1; the attested record against its twin → 0",
            [k.f("eve_seal_eq", m, m4, n) for n in (0, 1)] == [0, 0] and k.f("eve_seal_eq", m, twin, 0) == 0)
        row("ATTEST", "eve_seal_eq(epoch 3, epoch 3 again, 1) → 1", k.f("eve_seal_eq", m, m3b, 1) == 1)
    if k.has("eve_val_eq"):
        row("ATTEST", "eve_val_eq(epoch 3, epoch 4) → 0; (epoch 3, epoch 3 again) → 1",
            k.f("eve_val_eq", m, m4) == 0 and k.f("eve_val_eq", m, m3b) == 1)
    k.f("free_block_off", c4)

    # ── STAMP ──
    root, rtwin = record(k, [("room", "public"), ("n", "1")]), record(k, [("room", "public"), ("n", "1")])
    sha0 = k.sha(root)
    prev = scratch(k, k.sha(m))
    spec = scratch(k, SPEC); ev = scratch(k, EVALUATOR)
    rs = k.f("root_stamp", root, prev, 5, spec, ev)
    row("STAMP", "root_stamp → 0", rs == 0, f"got {rs}")
    row("STAMP", "the stamped root's SHA is unchanged (its CAS key)", k.sha(root) == sha0 == k.sha(rtwin))
    if k.has("eve_seal_eq"):
        row("STAMP", "eve_seal_eq(stamped, unstamped twin, 1) → 1", k.f("eve_seal_eq", root, rtwin, 1) == 1)
    fl = k.f("eve_hdr_flags", root) & 0xFFFFFFFF
    want = F("EXT", "HAS_EPOCH", "HAS_SPEC_ID", "HAS_PREV")
    row("STAMP", "FLAGS: EXT | HAS_EPOCH | HAS_SPEC_ID | HAS_PREV, not ATTESTED / HAS_GROUP / HAS_PRINCIPAL",
        fl & want == want and not fl & F("ATTESTED", "HAS_GROUP", "HAS_PRINCIPAL"), f"flags {fl:#x}")
    rd = lambda off, n: k.read(root + off, n)
    row("STAMP", "EPOCH, SPEC_ID, EVALUATOR, PREV_ROOT at their offsets",
        rd(L.EXTCID_EPOCH_OFF, L.EXTCID_EPOCH_SIZE) == (5).to_bytes(L.EXTCID_EPOCH_SIZE, "little")
        and rd(L.EXTCID_SPEC_ID_OFF, L.EXTCID_SPEC_ID_SIZE) == SPEC
        and rd(L.EXTCID_EVALUATOR_OFF, L.EXTCID_EVALUATOR_SIZE) == EVALUATOR
        and rd(L.EXTCID_PREV_ROOT_OFF, L.EXTCID_PREV_ROOT_SIZE) == k.sha(m))
    row("STAMP", "eve_seal_verify(stamped root) → 1", k.f("eve_seal_verify", root) == 1)
    row("STAMP", "attest on the stamped root → -1 (a root is not attested, H)", k.f("seal_block_attested", root, c, 0) == -1)
    row("STAMP", "stamp on the attested record → -1, its band unchanged",
        k.f("root_stamp", m, prev, 9, spec, ev) == -1 and band(k, m) == ctx_bytes(EPOCH))
    s = string(k, "not a collection root")
    row("STAMP", "a string block → -2 from both writers (G)",
        k.f("seal_block_attested", s, c, 0) == -2 and k.f("root_stamp", s, 0, 1, spec, ev) == -2)
    fresh_rec = record(k, [("text", "mask")])
    row("STAMP", "a mask carrying HAS_PREV → -3, nothing changed",
        k.f("seal_block_attested", fresh_rec, c, L.EXTCID_F_HAS_PREV) == -3 and not k.flags(fresh_rec) & L.EXTCID_F_EXT)
    gen = record(k, [("room", "genesis")])
    row("STAMP", "a genesis stamp (prev 0) → PREV_ROOT zero, HAS_PREV set",
        k.f("root_stamp", gen, 0, 1, spec, ev) == 0
        and k.read(gen + L.EXTCID_PREV_ROOT_OFF, L.EXTCID_PREV_ROOT_SIZE) == bytes(L.EXTCID_PREV_ROOT_SIZE)
        and k.flags(gen) & L.EXTCID_F_HAS_PREV)
    for b in (c, c2, prev, spec, ev): k.f("free_block_off", b)
    return k, m, root

def world2(path, k1, m, root):
    """world 2 adopts world 1's pages at the same addresses: its own engine and memory, the bytes copied"""
    eng = L.mk_engine()
    n = k1.mem.data_len()
    mem = L.mk_memory(eng)
    if mem.data_len() < n: mem.grow((n - mem.data_len() + 65535) // 65536)
    k = L.Kern(path, engine=eng, mem=mem)
    ctypes.memmove(k.base(), k1.base(), n)
    if k.has("alloc_set_current_thread_id"): k.f("alloc_set_current_thread_id", 2)
    row("ATTEST-X", "world 2 shares no memory with world 1", k.base() != k1.base())
    re, got = hdr_ext(k, m)
    row("ATTEST-X", "eve_hdr_ext in world 2 → 1, the band world 1 wrote", re == 1 and got == ext(k1, m))
    row("ATTEST-X", "eve_hdr_flags in world 2 equals world 1's", k.f("eve_hdr_flags", m) == k1.f("eve_hdr_flags", m))
    row("ATTEST-X", "eve_seal_verify in world 2: record 1, root 1",
        k.f("eve_seal_verify", m) == 1 and k.f("eve_seal_verify", root) == 1)
    bad = []
    for i in range(L.EXTCID_ATTEST_SIZE):
        p = m + L.EXTCID_ATTEST_OFF + i; b = k.read(p, 1)
        k.write(p, bytes([b[0] ^ 1]))
        if k.f("eve_seal_verify", m) != 0: bad.append(i)
        k.write(p, b)
    row("ATTEST-X", f"each of the {L.EXTCID_ATTEST_SIZE} attested bytes flipped → 0", not bad, f"verified anyway at {bad[:8]}")
    row("ATTEST-X", "restored → 1", k.f("eve_seal_verify", m) == 1)
    still = []
    for off in (L.EXTCID_EPOCH_OFF, L.EXTCID_PREV_ROOT_OFF):
        p = root + off; b = k.read(p, 1)
        k.write(p, bytes([b[0] ^ 1]))
        still.append(k.f("eve_seal_verify", root))
        k.write(p, b)
    row("ATTEST-X", "a root's EPOCH or PREV_ROOT byte flipped → still 1 (outside the digest, F)", still == [1, 1], f"{still}")

def main(argv):
    path = argv[1] if len(argv) > 1 else L.KERNEL_WASM
    w1 = world1(path)
    if w1: world2(path, *w1)
    print(f"{ROWS['n'] - ROWS['fail']}/{ROWS['n']} rows PASS")
    ok = ROWS["fail"] == 0 and ROWS["n"] > 0
    print("ATTEST-X PASS" if ok else "ATTEST-X FAIL")
    return 0 if ok else 1

if __name__ == "__main__":
    sys.exit(main(sys.argv))
