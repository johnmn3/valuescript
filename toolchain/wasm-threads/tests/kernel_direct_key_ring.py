#!/usr/bin/env python3
"""L04 C19 (RE-13), port-direct (tooling, not product code): the per-epoch key ring is back.

The real rows over kernel.wasm + runtime.wasm + the program-runtime module (wat2wasm of program-runtime.wat), one thread, WASI random_get served by os.urandom:
every won CAS (program_runtime.vs `kcas`, the row js/kr.runtime_cas_BANG is, and `kwrite`) advances the epoch and now issues that epoch a fresh 32-byte key and
12-byte IV in the slab's EEK ring (enc.vs, 64 entries); `rt-sweep` (js/kr.retire_sweep) drains the entries two epochs behind the oldest pinned reader. The rows
`rt-eek-count` / `rt-eek-key-hash` are js/kr.eek_count / eek_key_hash (core.vs). The contract is the work's C19 test (vs/test/vs/l04_c19_key_ring_test.vs since 2026-10-19,
when landed builders carried the rows; it was in test-xfail before): this harness states it on the rows themselves.

  e0   settle: three epoch advances and a sweep leave no live key
  e1   three won CASes leave three ring entries (the count is +3) whose key digests are three different numbers
  e2   after three epoch advances and the sweep the count is back to its base
  e3   a failed random_get issues NO key (the count does not move) and nothing traps — D-OPT-4: a won CAS draws only when the EEK pool
       has no slice for its epoch, so the pool is drained first and each of the two CASes is held to having tried the draw
  e4   200 won CASes with no sweep: the ring never exceeds its 64 entries and nothing traps; the entries are drained once the sweep runs
  e5   a reader pinned across 200 won CASes: no live key is overwritten (the ring stops issuing when its next slot holds a live key), the pin released and swept: drained
  e6   INFO only (set WASM_ENTROPY=1 for a wasm filler, NATIVE_ENTROPY=1 for wasmtime's own WASI random_get, the real crossing): ns per
       won CAS, these rows against <program-runtime-before.wasm>'s, over the same kernel; with either set, e6 runs alone
  e7   D-OPT-4: 192 won CASes from a drained pool draw exactly 3 times (one host call per 64 epochs) and their 192 key digests differ
  e8   D-OPT-4, the bound through the rows: a batch keys a won CAS 62 epochs after its draw (epochs advanced by rt-epoch-inc, no host
       call), and at 64 epochs it is shredded and the CAS's epoch keyed from a fresh draw

usage: kernel_direct_key_ring.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm> [<program-runtime-before.wasm>]
Prints `KEY-RING: n/m PASS`; exit 0 only when every check passes."""
import ctypes, os, sys, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import kernel_direct_pin_retire_threads as H

results = []


def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)


class Rig:
    def __init__(self, k, r, p):
        self.W = H.World(k, r, p, 1); self.t = self.W.t[0]
        if os.environ.get("KEY_RING_PREINIT"):          # a diagnostic only: the head the fix writes (-1), written by the host, to test the rest on a mirror that predates the fix
            root = self.t.K["enc_root"](); ctypes.c_int32.from_address(self.W.base + root + 64 + 64).value = -1
        self.root = self.t.K["enc_root"]()
        self.vals = [self.box(i) for i in range(64)]
        self.a = self.t.pr("rt-atom-new")(self.vals[0]); self.cur = self.vals[0]; self.n = 0

    def box(self, v):
        t = self.t; b = t.K["alloc_block"](3); t.K["eve_int32_cid"](b); ctypes.c_int32.from_address(self.W.base + b + 16).value = v; return b

    def cas(self):
        """one won CAS of the atom (the row js/kr.runtime_cas_BANG)"""
        self.n += 1; new = self.vals[self.n % 64]
        if new == self.cur: new = self.box(self.n + 1000)
        r = self.t.P["kcas"](self.a, self.cur, new); assert self.W.ld(r + 16) == 1, "CAS lost"; self.cur = new

    def pool(self):
        """enc.vs's EEK pool word (base + ENC_EEK_POOL): (the batch block, the next unserved slice)"""
        v = ctypes.c_uint64.from_address(self.W.base + self.root + 64 + 3912).value; return v >> 32, v & 0xffffffff

    def drain_pool(self):
        """won CASes until the pool has no unserved slice (the next won CAS must draw). The ring is kept clear by the sweep
        alone: settle's epoch advances would age the batch past the bound and redraw it, so the pool would never empty"""
        self.settle(); n = 0
        while self.pool()[0] and self.pool()[1] < 64:
            self.cas(); n += 1
            if n % 16 == 0: self.t.pr("rt-sweep")()
            assert n <= 130, f"the pool did not drain in {n} won CASes: {self.pool()}"
        self.t.pr("rt-sweep")()

    def calls(self): return getattr(self.W, "random_calls", 0)

    def count(self): return self.W.ld(self.t.pr("rt-eek-count")() + 16)
    def khash(self): return self.W.ld(self.t.pr("rt-eek-key-hash")() + 16)
    def settle(self):
        for _ in range(3): self.t.pr("rt-epoch-inc")()
        self.t.pr("rt-sweep")()


def main():
    k, r, p = sys.argv[1:4]; before = sys.argv[4] if len(sys.argv) > 4 else None
    host = "NATIVE" if os.environ.get("NATIVE_ENTROPY") else "WASM" if os.environ.get("WASM_ENTROPY") else None
    if host:                    # a timing host: e0-e8 need the counting, failable Python host, so only e6 runs
        if not before: sys.exit("e6 needs <program-runtime-before.wasm>")
        e6(k, r, p, before, host); print("KEY-RING: timing only (e0-e8 run without NATIVE_ENTROPY / WASM_ENTROPY)", flush=True); sys.exit(0)
    R = Rig(k, r, p)
    R.settle(); check("e0 settle: no live key after three epoch advances and a sweep", R.count() == 0, f"count {R.count()}")
    R.settle(); k0 = R.count(); hs = []
    for _ in range(3): R.cas(); hs.append(R.khash())
    check("e1 three won CASes: three ring entries with three different key digests", R.count() - k0 == 3 and len(set(hs)) == 3 and 0 not in hs, f"+{R.count() - k0} digests {hs}")
    for _ in range(3): R.t.pr("rt-epoch-inc")()
    R.t.pr("rt-sweep")()
    check("e2 three epoch advances and the sweep: the count is back to its base", R.count() == k0, f"{R.count()} vs {k0}")
    R.drain_pool(); w0 = R.pool(); R.W.random_fail = True; c0 = R.count(); n0 = R.calls()
    try: R.cas(); R.cas(); ok = True
    except Exception as e: ok = False; print("   trap:", e)
    check("e3 random_get failing: no key issued and no trap (each CAS tried the draw; the pool unchanged)",
          ok and R.count() == c0 and R.calls() == n0 + 2 and R.pool() == w0, f"count {c0} -> {R.count()}, draws tried {R.calls() - n0}")
    R.W.random_fail = False
    R.settle()
    try:
        for _ in range(200): R.cas()
        ok = True
    except Exception as e: ok = False; print("   trap:", e)
    c = R.count(); R.settle(); c2 = R.count()
    check("e4 200 won CASes with no sweep: the ring holds at most 64 live keys, no trap; drained by the sweep", ok and 0 < c <= 64 and c2 == 0, f"live {c} -> after sweep {c2}")
    R.settle(); e = R.t.pr("rt-epoch-pin")()
    try:
        for _ in range(200): R.cas()
        ok = True
    except Exception as ex: ok = False; print("   trap:", ex)
    c = R.count(); R.t.pr("rt-epoch-unpin")(e); R.settle(); c2 = R.count()
    check("e5 a reader pinned across 200 won CASes: the ring stops at 64 live keys (none overwritten), no trap; drained once the pin is released", ok and c <= 64 and c2 == 0, f"live {c} -> after unpin+sweep {c2}")
    # e7: one host call per 64 epochs
    R.drain_pool(); n0 = R.calls(); hs = []
    try:
        for i in range(192):
            R.cas(); hs.append(R.khash())
            if i % 16 == 15: R.t.pr("rt-sweep")()      # the ring kept clear WITHOUT advancing the epoch (settle's three advances would age the batch)
        ok = True
    except Exception as ex: ok = False; print("   trap:", ex)
    check("e7 192 won CASes from a drained pool: 3 host draws, 192 different key digests", ok and R.calls() - n0 == 3 and len(set(hs)) == 192 and 0 not in hs,
          f"draws {R.calls() - n0} distinct {len(set(hs))}")
    # e8: the bound, through the rows
    R.drain_pool(); n0 = R.calls()
    R.cas(); h0 = R.khash()                                                     # epoch E: a draw, slice 0
    for _ in range(61): R.t.pr("rt-epoch-inc")()
    R.t.pr("rt-sweep")(); R.cas(); h1 = R.khash()                               # epoch E + 62: slice 1, no draw
    in_window = R.calls() - n0 == 1 and h1 not in (0, h0)
    R.t.pr("rt-epoch-inc")(); R.t.pr("rt-sweep")(); R.cas(); h2 = R.khash()     # epoch E + 64: stale, shredded, a fresh draw
    check("e8 a batch keys a CAS 62 epochs after its draw with no host call; at 64 a fresh draw keys it",
          in_window and R.calls() - n0 == 2 and h2 not in (0, h0, h1) and R.pool()[1] == 1, f"draws {R.calls() - n0} pool {R.pool()}")


def e6(k, r, p, before, host):
    """INFO only: ns per won CAS in wasm (the row kcas, cas_loop: no Python between CASes), these rows against the before rows,
    over the same kernel; a fresh rig per sample, interleaved"""
    def ns_per_cas(p_):
        X = Rig(k, r, p_); N = 200000; t = X.t
        t.D["cas_loop"](X.a, X.vals[0], X.vals[1], 2000)                # warm (an even count: the atom holds vals[0] again)
        t0 = time.perf_counter(); t.D["cas_loop"](X.a, X.vals[0], X.vals[1], N)
        return (time.perf_counter() - t0) / N * 1e9
    pairs = [(ns_per_cas(before), ns_per_cas(p)) for _ in range(7)]
    med = lambda xs: sorted(xs)[len(xs) // 2]
    b_, a_ = med([x for x, _ in pairs]), med([y for _, y in pairs])
    print(f"INFO e6 [{host} entropy]: ns per won CAS in wasm, (the before rows, these) x7 interleaved, 200,000 CASes a sample: "
          + "; ".join(f"({x:,.0f}, {y:,.0f})" for x, y in pairs) + f"; median {b_:,.0f} -> {a_:,.0f} ({a_ - b_:+,.0f} ns); load "
          + open('/proc/loadavg').read().split()[0] + ". " + ("wasmtime's own WASI random_get: the host crossing IS in this number" if host == "NATIVE"
          else "a wasm xorshift filler: the host's random_get is NOT in this number"), flush=True)


if __name__ == "__main__":
    main()
    print(f"KEY-RING: {sum(results)}/{len(results)} PASS", flush=True)
    sys.exit(0 if results and all(results) else 1)
