#!/usr/bin/env python3
"""ks_flip_direct.py <kernel.wasm> — ks_enable over LIVE data, driven on kernel.wasm alone (U5.1, 2026-10-30).

The kernel-direct proof of the ks_enable fix (tooling, not product code; the python `wasmtime` package over one shared
memory, test/xfail/retirement-epochs/kernel_direct.py's harness). Before the flip the slab holds data a program would
hold: an ATOM committed three times (atom.vs version_seq 6), a block word published by CAS the way program_runtime.vs's
box table publishes its tables (+32776 / +32784 / +32788 / +32804) and rand's i64 state (+32808), and a 64-entry map.
Then `ks_enable` migrates every class-(d) span in place (ks.vs ks_migrate) and every value must read back identical —
through atom.vs's own atomics (atom_deref / atom_cas / atom_read_epoch) and through the domain-translating ops
(ks_atomic_*) a port module routes its words through; writes under the keystream must work; `ks_disable` must leave the
plaintext data identical. The checks that name atom.vs FAIL on a kernel whose atom.vs reads its version and epoch with
raw atomics (the ciphertext the migration left is read as a version: the deref wedges or the commit arithmetic runs on
ciphertext), and PASS on one that routes them through ks_atomic_*. The i64 checks run where the kernel exports
ks_atomic_load64 / cas64 / add64 (they are named SKIP elsewhere, never PASS).

Prints one PASS / FAIL / SKIP line per check, then `KS-FLIP-DIRECT: <p> passed, <f> failed, <s> skipped`; exit 0 only
when nothing failed."""
import ctypes, os, sys, importlib.util

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
_spec = importlib.util.spec_from_file_location("kd", os.path.join(VS, "test", "xfail", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(kd)

if len(sys.argv) < 2:
    print("usage: ks_flip_direct.py <kernel.wasm>", file=sys.stderr)
    sys.exit(2)
K = sys.argv[1]
k = kd.fresh(K)
k.f("alloc_set_current_thread_id", 1)
HAS64 = "ks_atomic_load64" in k.ex

npass = nfail = nskip = 0
def check(name, cond, detail=""):
    global npass, nfail
    if cond: npass += 1
    else: nfail += 1
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
def skip(name, why):
    global nskip
    nskip += 1
    print("SKIP " + name + "  [" + why + "]", flush=True)

M64 = (1 << 64) - 1
def s64(x):
    x &= M64
    return x - (1 << 64) if x >> 63 else x
def raw32(off): return k.ld(off)
def raw64(off): return ctypes.cast(k.base() + off, ctypes.POINTER(ctypes.c_int64))[0]

def box(v):
    # an INT32 box written through the shims (raw when the keystream is off, keyed when on) — kernel_direct's box()
    # stores its payload raw, which under the keystream would leave plaintext in a class-(d) block
    b = k.f("alloc_block", 3); assert b > 0, b
    k.f("eve_int32_cid", b); k.f("ks_store32", b + 16, v); return b
def slot_of(v):
    s = k.f("alloc_block", 4); assert s > 0, s
    k.f("slot_store_root", s, v); return s
def deref_val(a):
    out = k.f("alloc_block", 4); assert out > 0, out
    r = k.f("atom_deref", a, out)
    v = k.f("ks_load32", out + 16) if r == 1 else None
    k.f("free_block_off", out)
    return r, v
def cas(a, old, new):
    e = slot_of(old); n = slot_of(new)
    r = k.f("atom_cas", a, e, n)
    k.f("free_block_off", e); k.f("free_block_off", n)
    return r
def lookups(m, n):
    bad = []
    for i in range(n):
        r = k.f("hm_get_off", m, box(1000 + i))
        got = k.f("ks_load32", r + 16)
        if got != i: bad.append((i, got))
    return bad

# ── the slab before the flip ──
vals = [box(100 + i) for i in range(4)]
a = k.f("atom_alloc_root", vals[0])
for i in range(1, 4):
    assert cas(a, vals[i - 1], vals[i]) == 1, "pre-flip commit"
check("pre: the atom committed three times, version_seq 6 in memory", raw32(a + 16) == 6, raw32(a + 16))
w = k.f("alloc_block", 5); assert w > 0, w
k.f("ks_atomic_store32", w + 16, 0)
check("pre: a block's publish word CAS-published (the box table's shape)", k.f("ks_atomic_cas32", w + 16, 0, 0x1234567) == 0)
SEED, STEP = 0x0123456789ABCDEF, 0x9E3779B97F4A7C15
if HAS64:
    k.f("ks_atomic_store32", w + 24, 0); k.f("ks_atomic_store32", w + 28, 0)
    k.f("ks_atomic_cas64", w + 24, 0, s64(SEED))
    check("pre: an i64 word seeded and stepped (rand's +32808 shape)",
          (k.f("ks_atomic_add64", w + 24, s64(STEP)) & M64) == SEED and (raw64(w + 24) & M64) == (SEED + STEP) & M64)
m = k.f("hm_create")
for i in range(64): m = k.f("hm_assoc_off", m, box(1000 + i), box(i))
check("pre: a 64-entry map answers every key", lookups(m, 64) == [])

# ── the flip ──
gak = k.f("alloc_block", 3); assert gak > 0, gak
for i, c in enumerate(b"0123456789abcdef0123456789abcdef"): k.f("ks_store8", gak + i, c)
rc = k.f("ks_enable", gak); k.f("ks_sync")
check("ks_enable over the live slab answers 1, the flag on", rc == 1 and k.f("ks_enabled") == 1, rc)

# ── under the keystream ──
check("E1 the atom's version word is ciphertext in memory (the migration ran over its block)", raw32(a + 16) != 6, hex(raw32(a + 16) & 0xffffffff))
check("E2 ks_atomic_load32 reads the plaintext version 6", k.f("ks_atomic_load32", a + 16) == 6, k.f("ks_atomic_load32", a + 16))
check("E3 atom.vs atom_read_epoch reads the epoch 0 through the keystream", k.f("atom_read_epoch", a) == 0, k.f("atom_read_epoch", a))
r, v = deref_val(a)
check("E4 atom.vs atom_deref over the migrated atom answers 1 and the last committed value", r == 1 and v == vals[3], (r, v, vals[3]))
check("E5 atom.vs atom_cas commits over the migrated version", cas(a, vals[3], vals[0]) == 1)
check("E6 the commit advanced the version by 2 in the plaintext domain (6 -> 8)", k.f("ks_atomic_load32", a + 16) == 8, k.f("ks_atomic_load32", a + 16))
r, v = deref_val(a)
check("E7 atom_deref answers the value committed under the keystream", r == 1 and v == vals[0], (r, v, vals[0]))
b2 = k.f("atom_alloc_root", vals[1])
check("E8 an atom born under the keystream: its version reads 0 translated, ciphertext in memory",
      k.f("ks_atomic_load32", b2 + 16) == 0 and raw32(b2 + 16) != 0, (k.f("ks_atomic_load32", b2 + 16), hex(raw32(b2 + 16) & 0xffffffff)))
r, v = deref_val(b2)
check("E9 atom_deref of the atom born under the keystream", r == 1 and v == vals[1], (r, v, vals[1]))
check("E10 the block's publish word reads back plaintext through ks_atomic_load32", k.f("ks_atomic_load32", w + 16) == 0x1234567)
check("E11 ...and is ciphertext in memory", raw32(w + 16) != 0x1234567, hex(raw32(w + 16) & 0xffffffff))
if HAS64:
    check("E12 the i64 word reads back plaintext through ks_atomic_load64", (k.f("ks_atomic_load64", w + 24) & M64) == (SEED + STEP) & M64)
    check("E13 ks_atomic_add64 steps it in the plaintext domain (answers the old value)",
          (k.f("ks_atomic_add64", w + 24, s64(STEP)) & M64) == (SEED + STEP) & M64
          and (k.f("ks_atomic_load64", w + 24) & M64) == (SEED + 2 * STEP) & M64)
    check("E14 ks_atomic_cas64 swaps in the plaintext domain",
          (k.f("ks_atomic_cas64", w + 24, s64(SEED + 2 * STEP), 7) & M64) == (SEED + 2 * STEP) & M64
          and k.f("ks_atomic_load64", w + 24) == 7)
else:
    for n in ("E12", "E13", "E14"): skip(n + " the i64 domain ops", "this kernel exports no ks_atomic_load64")
check("E15 the map answers every key through the keystream", lookups(m, 64) == [])
m2 = m
for i in range(64, 96): m2 = k.f("hm_assoc_off", m2, box(1000 + i), box(i))
check("E16 32 assocs under the keystream, every key of the new map answers", lookups(m2, 96) == [])

# ── back off ──
rc = k.f("ks_disable"); k.f("ks_sync")
check("ks_disable answers 1, the flag off", rc == 1 and k.f("ks_enabled") == 0, rc)
check("D1 the atom's version is plaintext 8 in memory again", raw32(a + 16) == 8, raw32(a + 16))
check("D2 the atom born under the keystream holds plaintext version 0", raw32(b2 + 16) == 0, raw32(b2 + 16))
r, v = deref_val(a)
check("D3 atom_deref after the disable answers the value", r == 1 and v == vals[0], (r, v))
check("D4 atom_cas after the disable commits (8 -> 10)", cas(a, vals[0], vals[2]) == 1 and raw32(a + 16) == 10, raw32(a + 16))
check("D5 the publish word is plaintext in memory", raw32(w + 16) == 0x1234567)
if HAS64: check("D6 the i64 word is plaintext in memory", raw64(w + 24) == 7)
else: skip("D6 the i64 word", "this kernel exports no ks_atomic_load64")
check("D7 both maps answer every key", lookups(m, 64) == [] and lookups(m2, 96) == [])

print(f"KS-FLIP-DIRECT: {npass} passed, {nfail} failed, {nskip} skipped ({os.path.basename(K)})", flush=True)
sys.exit(0 if nfail == 0 else 1)
