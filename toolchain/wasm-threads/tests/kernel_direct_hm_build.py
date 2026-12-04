#!/usr/bin/env python3
"""U2.0 K6 (c-speed unit 2) kernel-direct: hamt.vs `hm_build_entries`, the one-pass canonical HAMT build (tooling, not product code).

python `wasmtime` over kernel.wasm alone (the harness of vs/test-xfail/retirement-epochs/kernel_direct.py, as kernel_direct_veclin.py).
Brief: docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md §3 K6; plan: vs/bench/runs-2026-11-05/cspeed/PLAN.md (`hm_build_entries`:
a counting sort per 5-bit level, collision buckets in key-byte order, each node sealed).

  build_413     hm_build_entries over 413 entries: one call answers a map root (hm_count = 413, every key readable by hm_get_off)
  build_10000   the same over 10,000 entries
  canonical     hm_check_canonical (hamt.vs:3491) = 0 over each built result, and the result's root SHA equals the generic chain's
                (hm_assoc_off one key at a time) -- the plan's "promotion = generic" equality at the kernel's own level. The SHA is the
                root's own digest at +32 (EXTCID_SHA_OFF); U2.0's rig read +80, EXTCID_SPEC_ID_OFF, which is zero in every map, so it
                compared nothing ("a SHA cell reads 0 until the seal" was that field) -- corrected in U2.1 K6c

Each case prints `RESULT <name> RED|GREEN|NOT-YET <what>`. NOT-YET names the missing export when the kernel does not export `hm_build_entries`
(the signature is the producer's to define: until it exists the rig cannot call it). While it is missing, `CONTROL` lines run the SAME checks over
the generic chain, so the rig's own harness is shown to read a canonical 413- and 10,000-key map as canonical (hm_check_canonical = 0) and a
GREEN is not vacuous. The entry-call adapter (ENTRY_CALL below) is the one place that knows the export's signature: U2.1 K6c defines it as
hm_build_entries(pairs, n), pairs n x [key_off:i32][val_off:i32] in slab memory (a key given twice keeps its last value, as the chain).

usage: kernel_direct_hm_build.py [<kernel.wasm>] [build_413 build_10000 canonical]   (default: the tree's kernel.wasm, every case)
exit 0 only when every case is GREEN."""
import ctypes, importlib.util, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "..", "..", "test", "xfail", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

ROOT_SHA_OFF = 32          # a sealed block's SHA-256: EXTCID_SHA_OFF (extcid.vs). U2.0 had 80 = EXTCID_SPEC_ID_OFF, zero in every map
ENTRY = "hm_build_entries"
VERDICT = {}


def result(name, verdict, what):
    VERDICT[name] = verdict
    print(f"RESULT {name} {verdict} {what}", flush=True)


def exported(k, name):
    try:
        k.ex[name]
        return True
    except Exception:
        return False


def sha(k, root): return ctypes.string_at(k.base() + root + ROOT_SHA_OFF, 32)


def entries(k, n):
    """n (key, value) pairs as int32 boxes: key i, value 7*i+1 (the same pairs the generic chain assocs)"""
    return [(k.box(i), k.box(7 * i + 1)) for i in range(n)]


def generic(k, pairs):
    r = k.f("hm_create")
    for kk, vv in pairs: r = k.f("hm_assoc_off", r, kk, vv)
    return r


def entry_call(k, pairs):
    """ENTRY_CALL: the one adapter to the export -- hm_build_entries(pairs, n) (hamt.vs, U2.1 K6c): the n (key, value) block
    offsets as n x [key_off:i32][val_off:i32] in slab memory, here one claimed 1-MB region (8 B a pair: 80 KB at 10,000)"""
    buf = k.f("claim_region"); assert buf > 0, buf
    for i, (kk, vv) in enumerate(pairs):
        k.st(buf + 8 * i, kk); k.st(buf + 8 * i + 4, vv)
    return k.f(ENTRY, buf, len(pairs))


def readable(k, root, pairs):
    """every key answers its own value (hm_get_off); first wrong index or None"""
    for i, (kk, vv) in enumerate(pairs):
        if k.f("hm_get_off", root, kk) != vv: return i
    return None


def survey(path, n, built):
    """(root, generic root, detail) for n entries; `built` False = the generic chain stands in (CONTROL)"""
    k = kd.fresh(path)
    pairs = entries(k, n)
    g = generic(k, pairs)
    r = g if not built else entry_call(k, pairs)
    cc = k.f("hm_check_canonical", r)
    cnt = k.f("hm_count", r)
    bad = readable(k, r, pairs)
    z = bytes(32)
    same = None if sha(k, r) == z or sha(k, g) == z else sha(k, r) == sha(k, g)   # None only for an unsealed root (both roots here are sealed: hm_assoc and the build seal theirs)
    return dict(cc=cc, count=cnt, bad=bad, same=same, sha=sha(k, r).hex()[:16], gsha=sha(k, g).hex()[:16])


def run(path, only):
    want = lambda c: not only or c in only
    k0 = kd.fresh(path)
    have = exported(k0, ENTRY)
    for name, n in (("build_413", 413), ("build_10000", 10000)):
        if not want(name): continue
        if not have:
            result(name, "NOT-YET", f"kernel.wasm does not export `{ENTRY}` (hamt.vs has no hm_build_entries; PLAN.md §3 Unit 2 table: hamt.vs)")
            continue
        try:
            s = survey(path, n, True)
        except Exception as e:
            result(name, "RED", f"{ENTRY} over {n} entries failed: {(str(e).strip().splitlines() or [repr(e)])[-1]}")
            continue
        ok = s["count"] == n and s["bad"] is None
        result(name, "GREEN" if ok else "RED", f"count {s['count']} (want {n}); first unreadable key {s['bad']}")
    if want("canonical"):
        for n in (413, 10000):
            if not have:
                c = survey(path, n, False)       # the control over the generic chain
                print(f"CONTROL canonical-{n} generic chain: hm_check_canonical={c['cc']} count={c['count']} unreadable={c['bad']} sha={c['sha']}", flush=True)
        if not have:
            result("canonical", "NOT-YET", f"no `{ENTRY}` export, so no built result to check (control over the generic chain printed above)")
        else:
            bad = []
            for n in (413, 10000):
                try:
                    s = survey(path, n, True)
                except Exception as e:
                    bad.append(f"{n}: {(str(e).strip().splitlines() or [repr(e)])[-1]}"); continue
                # U2.1-CHANGES.md K6c: GREEN needs the root SHA EQUAL to the chain's -- an unsealed root (None) is not a pass
                if s["cc"] != 0 or s["same"] is not True: bad.append(f"{n}: hm_check_canonical={s['cc']} sha {s['sha']} vs generic {s['gsha']} (equal: {s['same']})")
            result("canonical", "RED" if bad else "GREEN", "; ".join(bad) or "hm_check_canonical = 0 at 413 and 10,000; the root SHA (+32) equal to the generic chain's at both")


if __name__ == "__main__":
    args = sys.argv[1:]
    path = args.pop(0) if args and args[0].endswith(".wasm") else os.path.join(KDIR, "kernel.wasm")
    run(path, set(args))
    sys.exit(0 if VERDICT and all(v == "GREEN" for v in VERDICT.values()) else 1)
