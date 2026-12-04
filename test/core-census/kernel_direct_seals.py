#!/usr/bin/env python3
"""L09 C13 kernel-direct probe (tooling, not product code): python `wasmtime` over kernel.wasm alone, the harness of
vs/test-xfail/retirement-epochs/kernel_direct.py (as vs/test-xfail/persistence-tiers/kernel_direct_cid.py).

C13  the receipt behind rt-kstat-seals (program_runtime.vs) and child-sha (core.vs): eve.vs counts every child-image computation
     (_slot_image) in a per-thread wasm global, eve_seal_count.
  s1  an eager build of a 1,000-element vector raises the count by at least the child references written (31 full leaves sit under
      the trie root), and a reference's image is what the child's own SHA is.
  s2  the same build with the defer flag set (eve_defer_seal_set 1) raises it by none, and every child reference's SHA field reads
      32 zero bytes.
  s3  eve_child_image(blk, child) computes the image now into blk+EXTCID_SHA_OFF (32 bytes; +1 in the count), equal to the
      eager build's.
  s4  the flag restored (eve_defer_seal_set 0) writes eager references again (count rises again).
  s5  the eager-seal cost (C13 "Performance: measured, not gated"): a 20,000-element vector built by conj, flag off against
      flag on, in the same kernel; the wall times and the image counts are printed, nothing asserted beyond the counts.

usage: kernel_direct_seals.py <kernel.wasm> [s1 s2 s3 s4 ...]   (default: all)"""
import ctypes, importlib.util, os, re, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
# the harness stays in test/xfail/retirement-epochs (this probe moved to test/core-census with the graduation sweep)
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "..", "test", "xfail", "retirement-epochs",
                                                                  "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

# ExtCID v3 offsets, read by name (A4, offsets only): the slot layout from extcid.vs through v3_layout.py, the vector's from
# vec.vs's own globals. A reference is the 64-byte slot core (EXTCID_CORE); its address at INNER_OFFSET, its image at SHA_OFF.
lspec = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(lspec); lspec.loader.exec_module(L)
VEC_GLOBALS = L.read_globals(os.path.join(L.VS, "src", "vs", "kernel", "wasm", "vec.vs"),
                             re.compile(r"\(wasm/global\s+(VEC_[A-Z0-9_]+)\s+(-?\d+)\s*\)"))
VEC_TRIE_OFF, VEC_NODE_CHILDREN_OFF = VEC_GLOBALS["VEC_TRIE_OFF"], VEC_GLOBALS["VEC_NODE_CHILDREN_OFF"]
REF_SIZE, INNER_OFF, SHA_OFF = L.TABLE["EXTCID_CORE"], L.TABLE["EXTCID_INNER_OFF"], L.TABLE["EXTCID_SHA_OFF"]


def mem(k, off, n): return ctypes.string_at(k.base() + off, n)


def build(k, n):
    v = k.f("vec_create")
    for i in range(n): v = k.f("vec_conj_off", v, k.box(i))
    return v


def child_ref(k, v, i):
    """the parent's reference to child i of the vector's trie root (a 64-byte slot core): the root's trie slot (VEC_TRIE_OFF)
    names the node (INNER_OFFSET), whose child slots start at VEC_NODE_CHILDREN_OFF, EXTCID_CORE apiece (read in place)"""
    node = k.ld(v + VEC_TRIE_OFF + INNER_OFF)
    return node + VEC_NODE_CHILDREN_OFF + i * REF_SIZE


def run(path, only):
    k = kd.fresh(path)
    zero = b"\0" * 32
    want = lambda n: not only or n in only
    # s1: eager
    k.f("eve_defer_seal_set", 0)
    s0 = k.f("eve_seal_count"); v = build(k, 1000); s1 = k.f("eve_seal_count")
    ref = child_ref(k, v, 0)
    sha_eager = mem(k, ref + SHA_OFF, 32)
    child = k.ld(ref + INNER_OFF)
    if want("s1"):
        kd.check("s1: an eager 1,000-element build raises the count by at least 31 (one image per full leaf)", s1 - s0 >= 31,
                 f"{s0} -> {s1} (+{s1 - s0})")
        kd.check("s1: the eager reference's SHA is non-zero and is the child's own SHA", sha_eager != zero and sha_eager == mem(k, child + SHA_OFF, 32),
                 sha_eager.hex()[:16])
    # s2: deferred
    prev = k.f("eve_defer_seal_set", 1)
    d0 = k.f("eve_seal_count"); v2 = build(k, 1000); d1 = k.f("eve_seal_count")
    ref2 = child_ref(k, v2, 0)
    if want("s2"):
        kd.check("s2: eve_defer_seal_set answers the previous flag (0)", prev == 0, str(prev))
        kd.check("s2: the build under the defer flag raises the count by none", d1 == d0, f"{d0} -> {d1}")
        zeros = sum(1 for i in range(31) if mem(k, child_ref(k, v2, i) + SHA_OFF, 32) == zero)
        kd.check("s2: every one of the 31 child references' SHA field reads 32 zero bytes", zeros == 31, f"{zeros} of 31")
    # s3: on demand
    blk = k.f("alloc_block", 5)
    c0 = k.f("eve_seal_count")
    k.f("eve_child_image", blk, k.ld(ref2 + INNER_OFF))
    c1 = k.f("eve_seal_count")
    img = mem(k, blk + SHA_OFF, 32)
    if want("s3"):
        kd.check("s3: eve_child_image computes one image (+1 in the count)", c1 == c0 + 1, f"{c0} -> {c1}")
        kd.check("s3: the image is the one the eager build wrote (equal content, different addresses)", img == sha_eager and img != zero,
                 img.hex()[:16])
        kd.check("s3: the parent's reference still reads zeros (nothing written back)", mem(k, ref2 + SHA_OFF, 32) == zero)
    # s4: restored
    last = k.f("eve_defer_seal_set", 0)
    e0 = k.f("eve_seal_count"); build(k, 100); e1 = k.f("eve_seal_count")
    if want("s4"):
        kd.check("s4: eve_defer_seal_set answers the flag it replaced (1)", last == 1, str(last))
        kd.check("s4: the flag cleared writes eager references again (the count rises)", e1 > e0, f"{e0} -> {e1}")
    if want("s5"):
        n = 20000
        k.f("eve_defer_seal_set", 0)
        t0 = time.perf_counter(); a0 = k.f("eve_seal_count"); build(k, n); a1 = k.f("eve_seal_count"); te = time.perf_counter() - t0
        k.f("eve_defer_seal_set", 1)
        t0 = time.perf_counter(); b0 = k.f("eve_seal_count"); build(k, n); b1 = k.f("eve_seal_count"); td = time.perf_counter() - t0
        k.f("eve_defer_seal_set", 0)
        print(f"  s5 eager-seal cost, {n}-element vector by vec_conj_off: flag off {te:.2f} s ({a1 - a0} images) · flag on {td:.2f} s ({b1 - b0} images) · ratio {te / td:.2f}x")
        kd.check("s5: the deferred build computes no image, the eager one many", b1 == b0 and a1 > a0, f"{a1 - a0} vs {b1 - b0}")
    return kd.ok_all


if __name__ == "__main__":
    path = sys.argv[1]
    ok = run(path, set(sys.argv[2:]))
    print("KERNEL-DIRECT-SEALS: " + ("PASS" if ok else "FAIL"))
    sys.exit(0 if ok else 1)
