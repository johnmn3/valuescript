#!/usr/bin/env python3
"""MD-6's kernel-direct rows (docs/merkle/sorted-identity.md; D-MD-4): sorted collections are never seal-decided.
python `wasmtime` over kernel.wasm (and runtime.wasm + the program runtime for the SORTED rows), through MD-1's helpers
(kernel_merkle_eq.py beside it) and the harness vs/test-xfail/retirement-epochs/kernel_direct.py. Tooling, not product code.

  RB      the kernel's rb.vs trees (eval.vs's and the kernel core.vs's sorted maps and sets: no program reaches one): an rb
          map and an rb set built in three orders (ascending, descending, a stride permutation) at n = 40 and 300 —
          eve_seal_eq -1 for every pair in both modes (_seq_root_kind: not a vector or HAMT root), eve_val_eq 1 (the walk:
          rb_get by key bytes), one value / member apart eve_val_eq 0; nested in a vector or a map, the parent carries IDENT
          (_seq_tier1_bits) and its eve_seal_eq is -1; the count of distinct root seals over the three orders is printed
          (LLRB shape follows insertion order: INFO, not a row)
  SORTED  (with --runtime and --pr) the program runtime's sorted map and set (rt-sorted-map0 / rt-sorted-set0, then
          rt-passoc / rt-set-assoc — what (sorted-map) and (sorted-set) are: a HAMT root with the SORTED bit at +325 and,
          once written, its ordered index box in the metadata word at +332) built in the same three orders: the bit and
          the word present; the root seals EQUAL across the orders (the HAMT is canonical; the flag and the word lie
          outside the seal) and eve_seal_eq -1 all the same, both modes; the program's `=` (strict 0 leg:host.value-equals,
          strict 1 num-equals/2) true; one value apart false; nested in a vector, IDENT on the parent and -1; the hash-map
          and hash-set controls built the same three orders decided by the seal (eve_seal_eq 1)

usage: kernel_merkle_sorted.py <kernel.wasm> [--runtime <runtime.wasm> --pr <program-runtime.wasm>]
exit 0 iff every row PASS"""
import importlib.util, os, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
spec = importlib.util.spec_from_file_location("kme", os.path.join(HERE, "kernel_merkle_eq.py"))
E = importlib.util.module_from_spec(spec); spec.loader.exec_module(E)

IDENT = E.IDENT
ROWS = {"n": 0, "fail": 0}
def row(fam, label, ok, detail=""):
    ROWS["n"] += 1
    if not ok: ROWS["fail"] += 1
    print(("PASS " if ok else "FAIL ") + fam + " " + label + (f"  [{detail}]" if detail else ""), flush=True)
    return ok
def info(fam, label): print("INFO " + fam + " " + label, flush=True)

def orders(n):   # ascending, descending, a stride permutation (37 is coprime to every n used here)
    return {"asc": list(range(n)), "desc": list(reversed(range(n))), "stride": [(37 * i) % n for i in range(n)]}
PAIRS = [("asc", "desc"), ("asc", "stride"), ("desc", "stride")]


def rb_rows(path):
    for n in (40, 300):
        k = E.fresh(path)
        for kind in ("map", "set"):
            def build(ks, apart=False):
                if kind == "map":
                    return E.rbmap(k, [(k.box(i), k.box(-1 if apart and i == 7 else 10 * i)) for i in ks])
                return E.rbmap(k, [(k.box(-7 if apart and i == 7 else i), None) for i in ks], is_set=True)
            t = {name: build(ks) for name, ks in orders(n).items()}
            seals = {E.sha(k, r) for r in t.values()}
            info("RB", f"n {n} rb {kind}: {len(seals)} distinct root seal(s) over the three orders")
            row("RB", f"n {n} rb {kind}, three orders: eve_seal_eq -1 for every pair, both modes",
                all(k.f("eve_seal_eq", t[a], t[b], neg) == -1 for a, b in PAIRS for neg in (0, 1)))
            row("RB", f"n {n} rb {kind}, three orders: eve_val_eq 1 for every pair (the walk)",
                all(k.f("eve_val_eq", t[a], t[b]) == 1 and k.f("eve_val_eq", t[b], t[a]) == 1 for a, b in PAIRS))
            other = build(orders(n)["stride"], apart=True)
            row("RB", f"n {n} rb {kind}: one {'value' if kind == 'map' else 'member'} apart → eve_val_eq 0, eve_seal_eq -1",
                k.f("eve_val_eq", t["asc"], other) == 0 and k.f("eve_seal_eq", t["asc"], other, 1) == -1)
            va, vd = E.vec(k, [t["asc"]]), E.vec(k, [t["desc"]])
            row("RB", f"n {n} [rb {kind}] built two orders: the vector carries IDENT, eve_seal_eq -1, eve_val_eq 1",
                bool(E.bits(k, va) & IDENT) and bool(E.bits(k, vd) & IDENT)
                and k.f("eve_seal_eq", va, vd, 1) == -1 and k.f("eve_val_eq", va, vd) == 1,
                f"bits {E.bits(k, va)} / {E.bits(k, vd)}")
            ma, md = E.hmap(k, [(k.box(1), t["asc"])]), E.hmap(k, [(k.box(1), t["stride"])])
            row("RB", f"n {n} {{1 rb-{kind}}} built two orders: the map carries IDENT, eve_seal_eq -1, eve_val_eq 1",
                bool(E.bits(k, ma) & IDENT) and k.f("eve_seal_eq", ma, md, 1) == -1 and k.f("eve_val_eq", ma, md) == 1,
                f"bits {E.bits(k, ma)}")
        hm = E.hmap(k, [(k.box(i), k.box(10 * i)) for i in range(n)])
        rm = E.rbmap(k, [(k.box(i), k.box(10 * i)) for i in orders(n)["stride"]])
        row("RB", f"n {n} a hash map against the rb map with its entries: eve_seal_eq -1, eve_val_eq 1 both ways",
            k.f("eve_seal_eq", hm, rm, 1) == -1 and k.f("eve_seal_eq", rm, hm, 1) == -1
            and k.f("eve_val_eq", hm, rm) == 1 and k.f("eve_val_eq", rm, hm) == 1)


def sorted_rows(path, rtpath, prpath):
    sys.path.insert(0, os.path.join(VS, "toolchain", "wasm-threads", "tests"))
    import kernel_direct_pin_retire_threads as H
    W = H.World(path, rtpath, prpath, 1); t = W.t[0]; K, R, P = t.K, t.R, t.P
    TRUE = -1414812757
    def eq0(a, b): return P["leg:host.value-equals"](a, b) == 1
    def eq1(a, b): return W.ld(P["prog:vs.core/num-equals/2"](a, b)) == TRUE
    def num(x): return R["runtime_box_i32"](x)
    def flags(r): return W.bytes_at(r + 325, 1)[0]   # hamt.vs ROOT_FLAGS_OFF (v3: past the 64-B root slot)
    def sha(r): return W.bytes_at(r + 32, 32)        # EXTCID_SHA_OFF (FORMAT.md §2.1)
    def pvec(xs):
        v = K["vec_create"]()
        for x in xs: v = K["vec_conj_off"](v, x)
        return v
    def build(kind, ks, apart=False):
        if kind == "sorted-map":
            m = t.pr("rt-sorted-map0")()
            for i in ks: m = t.pr("rt-passoc")(m, num(i), num(-1 if apart and i == 7 else 10 * i))
        elif kind == "hash-map":
            m = t.pr("rt-map0")()
            for i in ks: m = t.pr("rt-passoc")(m, num(i), num(-1 if apart and i == 7 else 10 * i))
        elif kind == "sorted-set":
            m = t.pr("rt-sorted-set0")()
            for i in ks: m = t.pr("rt-set-assoc")(m, num(-7 if apart and i == 7 else i))
        else:   # hash-set: an empty set root (rt-map0 with KNC_FLAG_SET), then rt-set-assoc
            m = t.pr("rt-map0")(); K["hm_set_flag"](m, 1)
            for i in ks: m = t.pr("rt-set-assoc")(m, num(-7 if apart and i == 7 else i))
        return m
    n = 300
    for kind in ("sorted-map", "sorted-set", "hash-map", "hash-set"):
        r = {name: build(kind, ks) for name, ks in orders(n).items()}
        sorted_ = kind.startswith("sorted")
        if sorted_:
            row("SORTED", f"{kind}, three orders: the SORTED bit at +325 and an index box in the metadata word at +332",
                all(flags(x) & 2 and W.ld(x + 332) != 0 for x in r.values()),
                "flags " + " ".join(str(flags(x)) for x in r.values()) + "; meta " + " ".join(str(W.ld(x + 332)) for x in r.values()))
        seals = {sha(x) for x in r.values()}
        row("SORTED", f"{kind}, three orders: one root seal (the HAMT is canonical; flag and index outside the seal)",
            len(seals) == 1, f"{len(seals)} distinct")
        want = -1 if sorted_ else 1
        got = [K["eve_seal_eq"](r[a], r[b], neg) for a, b in PAIRS for neg in (0, 1)]
        row("SORTED", f"{kind}, three orders: eve_seal_eq {want} for every pair, both modes"
            + (" — equal seals, and still never seal-decided" if sorted_ else " (the control: decided by the seal)"),
            all(g == want for g in got), f"answers {got}")
        row("SORTED", f"{kind}, three orders: the program's = true for every pair, strict 0 and strict 1",
            all(eq0(r[a], r[b]) and eq1(r[a], r[b]) and eq1(r[b], r[a]) for a, b in PAIRS))
        other = build(kind, orders(n)["stride"], apart=True)
        row("SORTED", f"{kind}: one {'value' if kind.endswith('map') else 'member'} apart → the program's = false, both modes",
            not eq0(r["asc"], other) and not eq1(r["asc"], other) and not eq1(other, r["asc"]))
        va, vd = pvec([r["asc"]]), pvec([r["desc"]])
        if sorted_:
            row("SORTED", f"[{kind}] built two orders: one seal, IDENT on the vector → eve_seal_eq -1; the program's = true",
                sha(va) == sha(vd) and bool(W.ld(va + E.L.EXTCID_FLAGS_OFF) & IDENT) and K["eve_seal_eq"](va, vd, 1) == -1 and eq1(va, vd),
                f"bits {W.ld(va + E.L.EXTCID_FLAGS_OFF) & E.L.EXTCID_F_SEQ_ALL}")   # FLAGS: v3 @24 (v2 @40)
        else:
            row("SORTED", f"[{kind}] built two orders (the control): eve_seal_eq 1; the program's = true",
                K["eve_seal_eq"](va, vd, 1) == 1 and eq1(va, vd))
    sm, hm = build("sorted-map", orders(n)["desc"]), build("hash-map", orders(n)["asc"])
    row("SORTED", "a sorted map against the hash map with its entries: one seal; eve_seal_eq -1; the program's = true both ways",
        sha(sm) == sha(hm) and K["eve_seal_eq"](sm, hm, 1) == -1 and K["eve_seal_eq"](hm, sm, 1) == -1
        and eq1(sm, hm) and eq1(hm, sm))


def main():
    a = sys.argv[1:]
    if not a: print(__doc__); sys.exit(2)
    path = a[0]; rt = pr = None
    if "--runtime" in a: rt = a[a.index("--runtime") + 1]
    if "--pr" in a: pr = a[a.index("--pr") + 1]
    t0 = time.time()
    rb_rows(path)
    if rt and pr: sorted_rows(path, rt, pr)
    print(f"KERNEL-MERKLE-SORTED: {'PASS' if ROWS['fail'] == 0 else 'FAIL'} {ROWS['n'] - ROWS['fail']}/{ROWS['n']} rows; {time.time() - t0:.1f} s")
    sys.exit(0 if ROWS["fail"] == 0 else 1)

if __name__ == "__main__":
    main()
