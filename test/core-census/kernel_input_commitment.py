#!/usr/bin/env python3
"""MD-8, the input commitment kernel-direct (tooling, not product code): python `wasmtime` over kernel.wasm alone, the
harness of MD-0's kernel_merkle_canon.py beside it, whose builders it reuses. The brief is
docs/merkle/lanes/MD-build-lanes-2026-10-19.md §MD-8; the product is
vs/src/vs/meter/input.vs (vs.meter.input), its deftest vs/test/vs/meter_input_test.vs.

The commitment of an argument vector is the seal of the vector of the arguments' slot images: the vector the arguments
are conj'd into (vec_conj_off), its SHA @EXTCID_SHA_OFF. The deftest builds one 200-entry map eleven of P§4.5's twelve ways from a
program; the twelfth, S16 (the aegis seal mode, SHA + Poseidon), is retired with the switch (ExtCID v3 R-A1.3: one seal,
SHA-256). Here every
history is built kernel-side over MD-0's keyword family — {:k0 :v0 …}, keys [1][":k<i>"] ($kw_key), values the program
runtime's keyword blocks ('kwlf') — so a program's map literal of the same content is the same bytes:

  M1  the twelve histories (S01 ascending, S02 descending, S03 / S04 shuffled under two seeds, S06 transient, S08 a value
      detour, S09 single-key churn, S10 a dissoc detour, S11 dissoc half, S12 rebuild, S15 the defer-seal flag): the
      commitment of [m] is one value, and it is PINNED — the value the deftest pins for the same
      content built by a program (two harnesses, one commitment)
  M2  controls: one value differs, one key absent, [m 7] against [7 m]: another commitment each
  M3  the count from the root, re-hashed here with hashlib (independent of the kernel's SHA-256): the root block's image
      ([tag][count][the root child slot's SHA, 32 B]) hashes to its SHA @EXTCID_SHA_OFF, that SHA is the band the argument
      vector's tail leaf carries for it, the leaf's image hashes to the root's tail band, the vector root's image to the
      commitment; the count at 257 is 200; a forged count fails the first re-hash

usage: kernel_input_commitment.py [<kernel.wasm>]   exit 0 iff every row PASS"""
import gc, hashlib, importlib.util, os, random, re, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("canon", os.path.join(HERE, "kernel_merkle_canon.py"))
canon = importlib.util.module_from_spec(spec); spec.loader.exec_module(canon)
kd, mem, assoc, dissoc, build, transient_build = (canon.kd, canon.mem, canon.assoc, canon.dissoc, canon.build,
                                                  canon.transient_build)
FAM = canon.FAMS["keyword"]

# ExtCID v3 offsets, read by name (A4, offsets only — the PINNED hex below is A0's, re-minted after the build): the slot
# layout from extcid.vs through v3_layout.py (FORMAT.md §2.4 D/E: a slot is EXTCID_CORE bytes, its seal image its 32-B
# SHA), the vector's from vec.vs, the map root's from hamt.vs.
lspec = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(lspec); lspec.loader.exec_module(L)
def _globals(mod, prefix):
    return L.read_globals(os.path.join(L.VS, "src", "vs", "kernel", "wasm", mod),
                          re.compile(r"\(wasm/global\s+(" + prefix + r"[A-Z0-9_]+)\s+(-?\d+)\s*\)"))
CORE, INNER_OFF, SHA_OFF, OWN = L.TABLE["EXTCID_CORE"], L.TABLE["EXTCID_INNER_OFF"], L.TABLE["EXTCID_SHA_OFF"], L.TABLE["EXTCID_OWN"]
V = _globals("vec.vs", "VEC_")
VEC_TAIL_OFF, VEC_TRIE_OFF, VEC_TAIL_LEN_OFF, VEC_NODE_CHILDREN_OFF, VEC_ROOT_SIZE = (
    V["VEC_TAIL_OFF"], V["VEC_TRIE_OFF"], V["VEC_TAIL_LEN_OFF"], V["VEC_NODE_CHILDREN_OFF"], V["VEC_ROOT_SIZE"])
H = _globals("hamt.vs", "ROOT_")
ROOT_CHILD_OFF, ROOT_BLOCK_SIZE = H["ROOT_CHILD_OFF"], H["ROOT_BLOCK_SIZE"]
def sha(k, blk): return mem(k, blk + SHA_OFF, 32)

# the commitment of [{:k0 :v0 … :k199 :v199}] — vs/test/vs/meter_input_test.vs pins the same value for the program's map
PINNED = "sha256:33e943a73290b2b117ef3621175cd0d0f4a3a0ee6b25974e1793549b7fe77363"

ROWS = {"n": 0, "fail": 0}
def row(label, ok, detail=""):
    ROWS["n"] += 1
    if not ok: ROWS["fail"] += 1
    print(("PASS " if ok else "FAIL ") + label + (f"  [{detail}]" if detail else ""), flush=True)
    return ok


def commitment(k, *args):
    """the seal of the vector of the arguments' slot images: each conj'd into a fresh vector, its SHA @EXTCID_SHA_OFF"""
    v = k.f("vec_create")
    for a in args: v = k.f("vec_conj_off", v, a)
    return v, "sha256:" + sha(k, v).hex()


def seal_image(blk, h_slots):
    """THE SEAL IMAGE of a raw block (FORMAT.md §2.6): [tag][payload], each slot at h as its SHA (32 bytes at
    h + EXTCID_SHA_OFF; its head never hashed), the next slot at h + EXTCID_CORE (no block here is ATTESTED)"""
    out, cur = bytearray(), OWN
    for h in h_slots:
        out += blk[cur:h] + blk[h + SHA_OFF:h + SHA_OFF + 32]; cur = h + CORE
    return bytes(out + blk[cur:])


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "..", "src", "vs", "kernel", "wasm", "kernel.wasm")
    t0 = time.perf_counter()
    n = 200
    k = kd.fresh(path)
    ks = list(range(n))
    ref = build(k, FAM, ks)
    _, C = commitment(k, ref)
    print(f"INFO [ref] commitment {C}")

    def shuffled(seed): r = ks[:]; random.Random(seed).shuffle(r); return r
    def detour():
        m = build(k, FAM, range(2 * n))
        for i in range(n, 2 * n): m = dissoc(k, m, FAM.key(k, i))
        return m
    def vdetour():
        m = ref
        for i in range(0, n, 7): m = assoc(k, assoc(k, m, FAM.key(k, i), FAM.alt(k, i)), FAM.key(k, i), FAM.val(k, i))
        return m
    def half():
        m = ref
        for i in range(0, n, 2): m = dissoc(k, m, FAM.key(k, i))
        for i in range(0, n, 2): m = assoc(k, m, FAM.key(k, i), FAM.val(k, i))
        return m
    def rebuild():
        m = ref
        for i in ks: m = dissoc(k, m, FAM.key(k, i))
        for i in ks: m = assoc(k, m, FAM.key(k, i), FAM.val(k, i))
        return m
    def deferred():
        k.f("eve_defer_seal_set", 1)
        try: return build(k, FAM, ks)
        finally: k.f("eve_defer_seal_set", 0)

    histories = [("S01 insert ascending", lambda: build(k, FAM, ks)),
                 ("S02 insert descending", lambda: build(k, FAM, reversed(ks))),
                 ("S03 insert shuffled (seed 1)", lambda: build(k, FAM, shuffled(1))),
                 ("S04 insert shuffled (seed 2)", lambda: build(k, FAM, shuffled(2))),
                 ("S06 transient", lambda: transient_build(k, FAM, ks)),
                 ("S08 value detour", vdetour),
                 ("S09 single-key churn", lambda: assoc(k, dissoc(k, ref, FAM.key(k, 7)), FAM.key(k, 7), FAM.val(k, 7))),
                 ("S10 dissoc detour", detour),
                 ("S11 dissoc half, re-assoc", half),
                 ("S12 dissoc everything, rebuild", rebuild),
                 ("S15 built with eve_defer_seal_set 1", deferred)]
    for label, f in histories:
        m = f()
        _, c = commitment(k, m)
        row(f"M1 {label}: count {k.f('hm_count', m)}, commitment SAME", k.f("hm_count", m) == n and c == C, c[7:23])
    row("M1 the commitment is the one the program-level deftest pins", C == PINNED, f"{C} vs {PINNED}")

    seven = k.box(7)
    for label, args in [("one value differs", [assoc(k, ref, FAM.key(k, n // 2), FAM.alt(k, n // 2))]),
                        ("one key absent", [dissoc(k, ref, FAM.key(k, n // 3))]),
                        ("[m 7] against [m]", [ref, seven])]:
        row(f"M2 control, {label}: commitment DIFFERS", commitment(k, *args)[1] != C)
    row("M2 control, [m 7] against [7 m]: commitment DIFFERS", commitment(k, ref, seven)[1] != commitment(k, seven, ref)[1])

    # M3: the count from the root, re-hashed with hashlib
    v, c = commitment(k, ref, seven)
    vroot = mem(k, v, VEC_ROOT_SIZE)
    leaf_off = int.from_bytes(vroot[VEC_TAIL_OFF + INNER_OFF:VEC_TAIL_OFF + INNER_OFF + 4], "little")
    tail_len = int.from_bytes(vroot[VEC_TAIL_LEN_OFF:VEC_TAIL_LEN_OFF + 4], "little")
    leaf = mem(k, leaf_off, VEC_NODE_CHILDREN_OFF + CORE * tail_len)
    rb = mem(k, ref, ROOT_BLOCK_SIZE)
    band = lambda b, h: b[h + SHA_OFF:h + SHA_OFF + 32]
    rkey = hashlib.sha256(seal_image(rb, [ROOT_CHILD_OFF])).digest()
    row(f"M3 the {ROOT_BLOCK_SIZE}-B root block's image hashes (hashlib) to its SHA", rkey == band(rb, 0), rkey.hex()[:16])
    row("M3 that key is the band the argument vector's leaf carries at slot 0", band(leaf, VEC_NODE_CHILDREN_OFF) == rkey)
    lkey = hashlib.sha256(seal_image(leaf, [VEC_NODE_CHILDREN_OFF + CORE * i for i in range(tail_len)])).digest()
    row("M3 the leaf's image hashes to the vector root's tail band", band(vroot, VEC_TAIL_OFF) == lkey)
    top = hashlib.sha256(seal_image(vroot, [VEC_TAIL_OFF, VEC_TRIE_OFF])).digest()
    row("M3 the vector root's image hashes to the commitment", "sha256:" + top.hex() == c)
    row("M3 the count at 257 is the map's", int.from_bytes(rb[257:261], "little") == n == k.f("hm_count", ref))
    forged = rb[:257] + (n + 1).to_bytes(4, "little") + rb[261:]
    row("M3 a forged count fails the re-hash",
        hashlib.sha256(seal_image(forged, [ROOT_CHILD_OFF])).digest() != band(leaf, VEC_NODE_CHILDREN_OFF))

    del k; gc.collect()
    print(f"KERNEL-INPUT-COMMITMENT: {'PASS' if ROWS['fail'] == 0 else 'FAIL'} {ROWS['n'] - ROWS['fail']}/{ROWS['n']} rows; "
          f"{time.perf_counter() - t0:.1f} s")
    sys.exit(0 if ROWS["fail"] == 0 else 1)


if __name__ == "__main__":
    main()
