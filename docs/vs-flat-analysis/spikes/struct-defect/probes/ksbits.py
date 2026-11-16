#!/usr/bin/env python3
"""ksbits.py — are a block's seal-equality bits right when the keystream is ON? eve.vs _seal_bits_store writes FLAGS with
RAW atomics (load + cmpxchg) while every reader of FLAGS is a lowered (keystream-translated) load; ks.vs says a raw atomic
inside a block reads ciphertext. Driven on the committed kernel.wasm alone. Tooling, not product code."""
import importlib.util, os, struct, sys
VS = sys.argv[1] if len(sys.argv) > 1 else "/home/user/valuescript"
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(VS, "test", "core-census", "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
FLOAT64_CID = bytes([0xF6] * 8 + [0xF4] * 8)
def run(ks_on, trials=24):
    k = L.fresh(); F = k.f
    if ks_on:
        gak = F("alloc_block", 3)
        for i, c in enumerate(b"0123456789abcdef0123456789abcdef"): F("ks_store8", gak + i, c)
        rc = F("ks_enable", gak); F("ks_sync"); assert rc == 1 and F("ks_enabled") == 1, rc
    def fbox(v):
        b = F("alloc_block", 3); assert b > 0
        for i, c in enumerate(FLOAT64_CID): F("ks_store8", b + i, c)
        F("ks_store64", b + 16, struct.unpack("<q", struct.pack("<d", v))[0]); return b
    def ibox(v):
        b = F("alloc_block", 3); F("eve_int32_cid", b); F("ks_store32", b + 16, v); return b
    out = []
    for t in range(trials):
        # a vector of one double 0.0: its leaf and its root must carry DBL | ALIAS (64 | 256), plain view
        vz = F("vec_conj_off", F("vec_create"), fbox(0.0))
        vi = F("vec_conj_off", F("vec_create"), ibox(7))       # an INT32: no bit
        fz = F("ks_load32", vz + L.EXTCID_FLAGS_OFF); fi = F("ks_load32", vi + L.EXTCID_FLAGS_OFF)
        out.append((fz & 0xFFF, fi & 0xFFF, F("eve_seal_eq", vz, F("vec_conj_off", F("vec_create"), fbox(0.0)), 1),
                    F("eve_seal_eq", vi, F("vec_conj_off", F("vec_create"), ibox(7)), 1)))
    return out
for on in (0, 1):
    rows = run(on)
    want = (L.EXTCID_F_ACTIVE | L.EXTCID_F_DBL | L.EXTCID_F_ALIAS, L.EXTCID_F_ACTIVE)
    good = sum(1 for r in rows if (r[0], r[1]) == want)
    print(f"KSBITS keystream {'ON ' if on else 'OFF'}: {good}/{len(rows)} roots carry the expected FLAGS (a 0.0 vector {want[0]:#x}, an int vector {want[1]:#x})")
    seen = sorted({(hex(r[0]), hex(r[1])) for r in rows})
    print(f"KSBITS   FLAGS seen (0.0 vector, int vector): {seen[:10]}{' …' if len(seen) > 10 else ''}")
    print(f"KSBITS   eve_seal_eq of two equal 0.0 vectors (expect -1: DBL walks): {sorted({r[2] for r in rows})} · of two equal int vectors (expect 1): {sorted({r[3] for r in rows})}")
print("KSBITS done")
