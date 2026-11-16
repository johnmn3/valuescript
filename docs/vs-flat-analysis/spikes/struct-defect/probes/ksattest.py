#!/usr/bin/env python3
"""ksattest.py — do attest.vs's FLAGS claims (EXT / ATTESTED / HAS bits: _ats_claim, raw atomics) hold when the keystream
is ON? Driven on the committed kernel.wasm alone. Tooling, not product code."""
import importlib.util, os, struct, sys
VS = sys.argv[1] if len(sys.argv) > 1 else "/home/user/valuescript"
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(VS, "test", "core-census", "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
def run(ks_on, trials=24):
    k = L.fresh(); F = k.f
    if ks_on:
        gak = F("alloc_block", 3)
        for i, c in enumerate(b"0123456789abcdef0123456789abcdef"): F("ks_store8", gak + i, c)
        rc = F("ks_enable", gak); F("ks_sync"); assert rc == 1 and F("ks_enabled") == 1, rc
    def ibox(v):
        b = F("alloc_block", 3); F("eve_int32_cid", b); F("ks_store32", b + 16, v); return b
    def put(off, data):
        for i, c in enumerate(data): F("ks_store8", off + i, c)
    def plain(off, n): return bytes(F("ks_load8", off + i) & 255 for i in range(n))
    rows = []
    for t in range(trials):
        mk = lambda: F("vec_conj_off", F("vec_create"), ibox(7))
        r1, r2, r3 = mk(), mk(), mk()
        c1 = F("alloc_block", F("size_to_class", 128)); c2 = F("alloc_block", F("size_to_class", 128))
        put(c1, struct.pack("<Q", 5) + bytes(120)); put(c2, struct.pack("<Q", 6) + bytes(120))    # two epochs
        a1 = F("seal_block_attested", r1, c1, 0); a2 = F("seal_block_attested", r2, c2, 0)
        f1 = F("ks_load32", r1 + L.EXTCID_FLAGS_OFF) & 0xFFF
        want_att = L.EXTCID_F_ACTIVE | L.EXTCID_F_EXT | L.EXTCID_F_ATTESTED | L.EXTCID_F_HAS_EPOCH | L.EXTCID_F_HAS_SPEC_ID
        sp = F("alloc_block", F("size_to_class", 64)); put(sp, bytes(range(48)))
        s3 = F("root_stamp", r3, 0, 9, sp, sp + 32)
        f3 = F("ks_load32", r3 + L.EXTCID_FLAGS_OFF) & 0xFFF
        want_st = L.EXTCID_F_ACTIVE | L.EXTCID_F_EXT | L.EXTCID_F_HAS_EPOCH | L.EXTCID_F_HAS_SPEC_ID | L.EXTCID_F_HAS_PREV
        rows.append({"att_rc": (a1, a2), "att_flags_ok": f1 == want_att, "f1": f1,
                     "two_epochs_apart": plain(r1 + 32, 32) != plain(r2 + 32, 32),
                     "hdr_flags_reads_plain": (F("eve_hdr_flags", r1) & 0xFFF) == f1,
                     "verify": F("eve_seal_verify", r1), "stamp_rc": s3, "stamp_flags_ok": f3 == want_st, "f3": f3})
    return rows
for on in (0, 1):
    rows = run(on); n = len(rows)
    c = lambda key: sum(1 for r in rows if r[key])
    print(f"KSATT keystream {'ON ' if on else 'OFF'}: of {n} records — FLAGS as seal_block_attested claims them {c('att_flags_ok')} · "
          f"two equal vectors attested in two epochs seal apart {c('two_epochs_apart')} · eve_hdr_flags reads the plain FLAGS {c('hdr_flags_reads_plain')} · "
          f"eve_seal_verify 1: {sum(1 for r in rows if r['verify'] == 1)}")
    print(f"KSATT   of {n} roots — FLAGS as root_stamp claims them {c('stamp_flags_ok')}; rcs {sorted({r['att_rc'] for r in rows})} {sorted({r['stamp_rc'] for r in rows})}")
    print(f"KSATT   record FLAGS seen {sorted({hex(r['f1']) for r in rows})[:8]} · root FLAGS seen {sorted({hex(r['f3']) for r in rows})[:8]}")
print("KSATT done")
