#!/usr/bin/env python3
"""MF1's conformance test through this work's read-row guard (L14 unit 7 round 3; reworded in round 3c to the operator
ruling of 2026-10-13, late evening ET: master plan §8, L04 "MF1 — the ruling") — kernel-direct (python `wasmtime` over
kernel.wasm; tooling, not product code). The kernel calls are the ones a program-runtime guard makes, in the guard's order
(pm_enter -> retire_begin_read then the policy's eve_region_release; pm_leave -> retire_end_read; a fault's
eve_page_adopt_b64), over THREE rows of one form, as L04's `kernel_direct.py mf1` replays them:

    row 1  `(get m :a)`   answers X — a block in page P
    row 3  `(get m2 :b)`  its tick EVICTS P and two more pages (each eviction advances the epoch)
    row 2  `(f X ...)`    FAULTS (a page the tier serves), the adoption takes a region

THE RULING (2026-10-13 late evening ET): no unit pin; MF-1 is a conformance bug fixed at the producer in L04. A value one
row returns and a later row of the same form consumes is the form's own data and must read its OWN bytes after its page was
evicted and the policy kept running. The fix (coordinator decision 2026-10-14 under the ruling, work doc L04 "MF1 — the fix";
round 2b, ruling A of 2026-10-14 12:50 AM ET): the form HOLDS the region of a value where it becomes the form's data — the
compiled let / loop local's r.h after the local.set (program_runtime.vs pg_hold_bind -> kernel eve_region_bind; a row's answer
holds nothing, pm_leave only unpins) — until the binding's scope ends (r.l) or the registration lifetime of the form ends
(eve_hold_release_to); the policy's eviction proceeds (residency is the bound's), the REUSE of a held region is refused — the
arbitration the ruling asks for.

  eviction   P's region is evicted (EVCT) and stamped, before row 2                          -> asserted
  held       row 2's adoption does NOT take P's region (a held region is never replaced)      -> asserted (was: it DID take it)
  raw        the value X, held by row 2 as the RAW OFFSET row 1 answered, reads its own bytes -> PASS with the hold
  slot       the value reached again THROUGH ITS SLOT (the page id: eve_slot_resolve -> the fault -> the page back from the
             tier) reads its own bytes                                                         -> PASS
  reuse      an UNHELD evicted region is still reused (the free list's `reuses` moves; regions claimed grow by the one bump
             row 2 needed, not by the reuses), and after the form's end the held region is claimable again -> asserted
             (RETARGETED 2026-10-14 by the coordinator's decision, one clause: the round-3 draft asserted "row 2's adoption took
             P's region" — the HELD region itself being reused — because it assumed the page is reloaded on read; the ruling
             permits a non-resident held page, and the hold is the arbitration chosen. Eviction happens, via-root reads, and the
             span-pin control are unchanged.)
  control    a pin spanning all three rows (an L04 C16 reader unit — withdrawn as a mechanism): no region is reused at all and
             the raw read is intact — kept as the contrast: the hold stops one region's reuse, the pin stops every reuse

The consuming read was a RAW-OFFSET read (measured, L14 round 3): the guard `pg_rt_get [a0 a1]` (program_runtime.vs, reached by
`leg:r.g [c k]`) hands its argument `a0`, a slab offset the compiled form holds in a local, to runtime.wasm's runtime_get, which
loads the block header at that offset (hm_get's read_root_child the same), with no page CID and no table in the path — which is
why the discipline is a hold on the holder's side of the transition, not a check on the read. See vs/docs/semantics.md, the
working set. usage: cross_row.py <kernel.wasm>"""
import base64, importlib.util, os, sys

HERE = os.path.dirname(os.path.realpath(__file__))
spec = importlib.util.spec_from_file_location("kdc", os.path.join(HERE, "kernel_direct_cid.py"))
kdc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(kdc)
kd, mem, wr, region_base, REGION = kdc.kd, kdc.mem, kdc.wr, kdc.region_base, kdc.REGION


def main():
    path = sys.argv[1]
    a, pages = kdc.run1_pages(path, 24)

    def text(i):
        return base64.b64encode(mem(a, pages[i][1], REGION))

    def scenario(span_pin):
        k = kd.fresh(path)
        t0 = k.f("claim_region"); k.f("claim_region")
        slots = []
        for sl, _ in pages:
            s = k.f("alloc_block", 6); wr(k, s, sl); slots.append(s)
        want = k.f("alloc_block", 2)

        def adopt(i):
            tx = text(i); wr(k, t0, tx); wr(k, want, pages[i][0][:16])
            return k.f("eve_page_adopt_b64", t0, len(tx), want)

        for i in range(3):
            assert adopt(i) > 0
        assert k.ld(148) != 0                                       # the slab has a CID-to-region table: the guards pin
        ev0 = kdc.region_stats(k)["evictions"]
        outer = k.f("retire_begin_read") if span_pin else -1        # the control's harness pin around all the rows
        g1 = k.f("retire_begin_read")                               # ROW 1: pm_enter
        x = k.f("eve_slot_resolve", slots[0])                       # its RESULT X: a block in page 0's region
        P = region_base(x)
        k.f("retire_end_read", g1)                                  # pm_leave: the pin released, the answer held by nothing
        if "eve_region_bind" in k.ex: k.f("eve_region_bind", x)     # the form binds X to a local: the emitter's r.h holds its region (the fix)
        Pn = [region_base(k.f("eve_slot_resolve", slots[i])) for i in (1, 2)]   # the two other pages' regions (never answered to the form)
        g3 = k.f("retire_begin_read")                               # ROW 3: pm_enter, then its tick
        st = [k.f("eve_region_release", region_base(k.f("eve_slot_resolve", slots[i]))) for i in range(3)]
        k.f("retire_end_read", g3)
        evicted = kdc.region_stats(k)["evictions"] - ev0
        magic = k.ld(P)                                             # P's region header word: EVCT once evicted
        g2 = k.f("retire_begin_read")                               # ROW 2: consumes X; pm_enter
        q = adopt(10)                                               # its fault adopts a page into a region
        raw = (k.ld(x + 16), k.ld(x + 20))                          # the raw-offset read of X (hm_get / runtime_get's load)
        k.f("retire_end_read", g2)
        # the page-addressed read of the same value: through its slot, after the eviction and the reuse
        r = k.f("eve_slot_resolve", slots[0])
        faulted = r == -1
        if faulted:
            assert adopt(0) > 0
            r = k.f("eve_slot_resolve", slots[0])
        via_slot = (k.ld(r + 16), k.ld(r + 20)) if r > 0 else None
        if outer >= 0:
            k.f("retire_end_read", outer)
        # the policy keeps running: the epochs move on, the next adoption (page 11) takes an evicted region NOT held
        claimed0 = kdc.region_stats(k)["claimed"]; reuses0 = kdc.region_stats(k)["reuses"]
        for _ in range(4): k.f("retire_epoch_inc")
        q11 = adopt(11)
        st11 = kdc.region_stats(k)
        raw11 = (k.ld(x + 16), k.ld(x + 20))
        # the form ends: its holds are released; the held region is claimable again
        if "eve_hold_release_to" in k.ex: k.f("eve_hold_release_to", 0)
        q12 = adopt(12)
        return dict(P=P, q=q, raw=raw, st=st, evicted=evicted, magic=magic, faulted=faulted, via_slot=via_slot, x=x,
                    q11=q11, reuses=st11["reuses"] - reuses0, claimed=st11["claimed"] - claimed0, raw11=raw11, q12=q12,
                    Pn=Pn)

    OWN = (0, 0x5eed0000)
    s = scenario(False)
    print(f"  cross-row (the guards' own pins): X in region {s['P']:#x}; stamps {s['st']}; evictions {s['evicted']}; P's header word "
          f"{s['magic']:#x}; row 2's adoption landed in {s['q']:#x}; X read raw: marker {s['raw'][0]} (its own is 0); through its "
          f"slot: faulted {s['faulted']}, marker {s['via_slot'][0] if s['via_slot'] else None}")
    kd.check("CROSS-ROW setup: the eviction happened — P and two more pages were evicted by row 3's policy before row 2",
             s["evicted"] == 3 and all(x != -1 for x in s["st"]) and s["magic"] == kdc.EVCT,
             f"evictions {s['evicted']}, stamps {s['st']}, P's header word {s['magic']:#x}")
    kd.check("CROSS-ROW held: row 2's adoption did NOT take P's region — the region of a value the form holds is never replaced "
             "(the round-3 draft asserted the opposite; see the header)", s["q"] != s["P"], f"{s['q']:#x} vs P {s['P']:#x}")
    kd.check("CROSS-ROW reuse (retargeted, coordinator decision 2026-10-14): an UNHELD evicted region is reused — the next adoption, "
             "with the epoch gate clear, takes the page-1 region (the oldest eligible not held), the free list's reuse counter moves, and "
             "regions claimed grew by the one bump row 2 needed (the bound: <= 64 + 4, here +1)",
             s["q11"] == s["Pn"][0] and s["reuses"] == 1 and s["claimed"] == 0 and s["q"] != s["Pn"][0],
             f"q11 {s['q11']:#x} vs page-1 region {s['Pn'][0]:#x}; reuses +{s['reuses']}; claimed +{s['claimed']} after row 2's bump")
    kd.check("CROSS-ROW held (still): after that reuse X still reads its own bytes (marker 0)", s["raw11"] == OWN, f"{s['raw11']}")
    kd.check("CROSS-ROW end of the form: its holds released, the held region is claimable again — the next adoption takes P",
             s["q12"] == s["P"], f"{s['q12']:#x} vs P {s['P']:#x}")
    kd.check("CROSS-ROW page-addressing: the value reached again THROUGH ITS SLOT after the eviction and the reuse faults the "
             "page back and reads its own bytes (marker 0)", s["faulted"] and s["via_slot"] == OWN, f"{s['faulted']}, {s['via_slot']}")
    kd.check("CROSS-ROW MF-1 (the compiled raw-offset read, pg_rt_get a0 -> runtime_get): the value X row 1 answered, "
             "read by row 2 as the raw offset it holds, reads its own bytes (marker 0) after its page was evicted and row 2's "
             "fault and adoption ran", s["raw"] == OWN, f"X reads marker {s['raw'][0]} seed {s['raw'][1]:#x}: another page's bytes")
    c = scenario(True)
    print(f"  cross-row control (a pin around all three rows): reuse landed {c['q']:#x} vs P {c['P']:#x}; X as held: marker {c['raw'][0]}")
    kd.check("CROSS-ROW control: a harness pin spanning the rows keeps P's region from being reused, and X reads its own "
             "bytes — a control of the replay, never the fix (pinning is not a correctness requirement)", c["q"] != c["P"] and c["raw"] == OWN,
             f"{c['q']:#x} vs {c['P']:#x}, {c['raw']}")
    print("CROSS-ROW:", "PASS" if kd.ok_all else "FAIL")
    sys.exit(0 if kd.ok_all else 1)


main()
