#!/usr/bin/env python3
"""L14 kernel-direct probe (tooling, not product code): python `wasmtime` over kernel.wasm alone, one shared memory, the
harness of vs/test-xfail/retirement-epochs/kernel_direct.py (a host provisions the page-CID salt: fresh() writes 32 random bytes).

C4  the CIDs of consecutive pages are not predictable from the page sequence: no two share an 8-byte prefix beyond the class
    byte, none is the previous plus one.
C5  every child slot carries its child's page CID, inner offset and SHA-256 on the DEFAULT path (AEGIS_SEAL 0): a map root's
    slot, a hamt node's slots, a vec / list slot; two equal maps built at different addresses seal equal (SHA@80) — the seal masks
    the addressing prefix, the page CID included.
C6  the slot resolver: eve_slot_check answers 1 for a slot whose CID names the region its offset lies in (or is zero: a legacy
    slot), 0 for one that does not.

C6x cross-slab (L14 follow-up): run 1's pages adopted into run 2 through the CID-to-region table (eve_page_register,
    eve_page_adopt_b64) read back equal; an absent page is a catchable page fault naming its CID; M2: an unresolved slot is a
    fault, not nil.
M1  every slot the kernel writes (collections) carries a page CID.
C5d the defer flag (per thread, eve_defer_seal_set): slot SHA@80 zero, page CID filled, parents seal as eager.
R3  round 3: B2 a value whose page is absent faults the get, and the get answers once the page is adopted; F2 a CID
    registered twice answers the first base, adoption of a held CID claims no region; F5 adopted pages are never handed
    to the allocator, a refused page's region is released (FRGN); F7 a zero CID on an ACTIVE slot inside an adopted page
    is a fault; B1 (with --runtime runtime.wasm) an atom minted by runtime_atom CASes on the first try along kcas's path.
U7  unit 7, THE WORKING-SET BOUND (plan C9 / C16 / C17; the coordinator's ruling of 2026-10-13): 256 pages of run 1 read
    by run 2 through its table under a bound of 64 adopted pages — the policy (the twin of vs.tier's in-memory policy:
    past the bound, release the oldest-registered pages, kernel eve_region_release) keeps the resident pages <= 64 and,
    because alloc.vs's free list hands evicted regions out again (claim_region_reuse, gated by retire.vs's
    retire_min_safe_epoch), the regions run 2 CLAIMS stay <= 64 + its working set, not 256; every page read twice reads
    right (reloads > 0); a reader pinned on an epoch keeps the region it could see out of every claim until it unpins,
    then the region is reused; a refused page's region is reused (the FRGN leak); the retire walker and free_block_off
    never write into an adopted or evicted region; an evicted region's CID still reaches a slot written for a child in it;
    the per-thread serve depth (eve_pm_depth). C12's value window (an adopted region the caller keeps: eve_region_evict
    + eve_region_reusable before it is written again) under a pinned reader.

U7R2 unit 7 round 2 (the unit-7 audit): M1 a row whose argument page the policy evicts mid-row reads its own bytes under the
    guard's pin (program_runtime.vs pm_enter: retire_begin_read for the row's duration), and — the control — reads another
    page's bytes without it; N3 a refused page's region is reused at once; N6 the epoch gate's ring scan stays bounded under
    10,000 evictions (eve.vs _pt_min_safe advances the sweep floor, as retire_sweep does).

usage: kernel_direct_cid.py <kernel.wasm> [c4] [c5] [c6] [c6x] [m1] [c5d] [r3] [u7] [u7r2] [b1 <runtime.wasm>] [perf] [perf2]
       (default: c4 c5 c6 c6x m1 c5d r3 u7 u7r2)"""
import ctypes, importlib.util, os, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

HEADER, REGION = 65536, 1 << 20
ROOT_CHILD = 261          # a T_MAP / T_LIST root's one child slot (eve.vs seal slot inventory)


def mem(k, off, n): return ctypes.string_at(k.base() + off, n)
def region_base(off): return HEADER + ((off - HEADER) // REGION) * REGION
def page_cid(k, off): return mem(k, region_base(off) + 4, 16)
def has_export(k, name): return name in k.ex._extern_map if hasattr(k.ex, "_extern_map") else True


def c_c4(path):
    k = kd.fresh(path)
    cids = []
    for cls in range(2, 12):                       # one fresh page per class: the allocator mints a page CID for each
        b = k.f("alloc_block", cls); assert b > 0, b
    ctr = k.ld(0)
    for r in range(ctr):
        base = HEADER + r * REGION
        if k.ld(base) == 0x50414745:               # PAGE_MAGIC 'PAGE'
            cids.append(mem(k, base + 4, 16))
    kd.check("C4 setup: more than 8 pages carry a CID", len(cids) > 8, f"{len(cids)} pages")
    # the pages minted by THIS run (after the image's): the tail of the list
    mine = cids[-8:] if len(cids) > 8 else cids
    pre = {c[1:9] for c in mine}
    kd.check("C4: no two CIDs share their bytes 1..8 (the prefix beyond the class byte)", len(pre) == len(mine), f"{len(pre)} distinct of {len(mine)}")
    seqlike = any(int.from_bytes(b[1:9], "little") == int.from_bytes(a[1:9], "little") + 1 for a, b in zip(mine, mine[1:]))
    kd.check("C4: no CID is the previous plus one", not seqlike, " ".join(c.hex() for c in mine[:4]))
    zero_tail = sum(1 for c in mine if c[8:] == b"\0" * 8)
    kd.check("C4: the CIDs are not [seq | 0] (their high half is not zero)", zero_tail == 0, f"{zero_tail} of {len(mine)} have a zero high half")
    k2 = kd.fresh(path)
    k2.f("alloc_block", 7)
    c1 = [mem(k, HEADER + r * REGION + 4, 16) for r in range(k.ld(0)) if k.ld(HEADER + r * REGION) == 0x50414745]
    c2 = [mem(k2, HEADER + r * REGION + 4, 16) for r in range(k2.ld(0)) if k2.ld(HEADER + r * REGION) == 0x50414745]
    kd.check("C3 (kernel half): two boots with different salts mint different CIDs for their first new page", c1[-1] != c2[-1] or c1 == c2 == [], f"{c1[-1].hex()} vs {c2[-1].hex()}")
    return kd.ok_all


def slot_report(k, slot):
    child = k.ld(slot + 16)
    return {"cid": mem(k, slot, 16), "child": child, "region_cid": page_cid(k, child), "sha": mem(k, slot + 80, 32),
            "child_sha": mem(k, child + 80, 32), "ver": k.ld(slot + 32), "flags": k.ld(slot + 40)}


def c_c5(path):
    k = kd.fresh(path)
    m = k.mkmap(40)
    r = slot_report(k, m + ROOT_CHILD)
    kd.check("C5 map root slot: PAGE_CID@0 is the child's region CID", r["cid"] == r["region_cid"] and r["cid"] != b"\0" * 16, f"slot {r['cid'].hex()} region {r['region_cid'].hex()}")
    kd.check("C5 map root slot: SHA@80 is the child's own SHA-256 (non-zero)", r["sha"] == r["child_sha"] and r["sha"] != b"\0" * 32, r["sha"].hex()[:16])
    kd.check("C5 map root slot: version 2, flags ACTIVE", r["ver"] == 2 and r["flags"] == 1, f"ver {r['ver']} flags {r['flags']}")
    # a hamt node's child slots (bitmap node: children at +269 + i*256, count = popcount(node_bm @ +265))
    node = r["child"]
    bm = k.ld(node + 265)
    cc = bin(bm & 0xffffffff).count("1")
    ok = cc > 0
    for i in range(cc):
        s = slot_report(k, node + 269 + i * 256)
        ok = ok and s["cid"] == s["region_cid"] and s["cid"] != b"\0" * 16 and s["sha"] == s["child_sha"]
    kd.check("C5 hamt node: every one of its child slots carries CID + SHA", ok, f"{cc} child slots")
    # vec and list slots
    v = k.f("vec_create")
    for i in range(70): v = k.f("vec_conj_off", v, k.box(i))
    rv = slot_report(k, v + 529)                    # the trie slot of a vec root (eve.vs: T_VEC root slots at +273 tail, +529 trie)
    rt = slot_report(k, v + 273)
    kd.check("C5 vec root: the tail slot carries CID + SHA", rt["cid"] == rt["region_cid"] and rt["cid"] != b"\0" * 16 and rt["sha"] == rt["child_sha"], rt["cid"].hex())
    kd.check("C5 vec root: the trie slot carries CID + SHA (70 elements: a trie exists)", rv["cid"] == rv["region_cid"] and rv["cid"] != b"\0" * 16, rv["cid"].hex())
    # (the kernel-layout set root of set.vs is gone: EM0 unit 2, DEAD-CODE.md §2 — a VS set is a map root with a flag bit)
    l = k.f("list_create")
    for i in range(5): l = k.f("list_conj_off", l, k.box(i))
    rl = slot_report(k, l + ROOT_CHILD)
    kd.check("C5 list root: the head slot carries CID + SHA", rl["cid"] == rl["region_cid"] and rl["cid"] != b"\0" * 16 and rl["sha"] == rl["child_sha"], rl["cid"].hex())
    # content equality: the same entries built twice (different addresses) seal equal; the CID never reaches a digest
    a = k.mkmap(60); b = k.mkmap(60)
    kd.check("C5 seal: two equal maps at different addresses have equal SHA@80", a != b and mem(k, a + 80, 32) == mem(k, b + 80, 32), f"{a} {b}")
    a2 = k.f("hm_assoc_off", a, k.box(1000), k.box(1)); b2 = k.f("hm_assoc_off", b, k.box(1000), k.box(1))
    kd.check("C5 seal: equal after the same write too", mem(k, a2 + 80, 32) == mem(k, b2 + 80, 32))
    c = k.f("hm_assoc_off", a, k.box(1000), k.box(2))
    kd.check("C5 seal: a different value seals differently", mem(k, a2 + 80, 32) != mem(k, c + 80, 32))
    return kd.ok_all


def c_c6(path):
    k = kd.fresh(path)
    if "eve_slot_check" not in [e for e in dir(k.ex)] and not hasattr(k.ex, "get") :
        pass
    m = k.mkmap(10)
    slot = m + ROOT_CHILD
    try:
        ok = k.f("eve_slot_check", slot)
    except Exception as e:
        kd.check("C6 eve_slot_check is exported", False, str(e)[:100]); return kd.ok_all
    kd.check("C6 a slot whose CID names its child's region checks out", ok == 1, str(ok))
    saved = mem(k, slot, 16)
    for i in range(16): ctypes.cast(k.base() + slot + i, ctypes.POINTER(ctypes.c_uint8))[0] ^= (1 if i == 5 else 0)
    kd.check("C6 one flipped bit in the slot's CID fails the check", k.f("eve_slot_check", slot) == 0)
    for i in range(16): ctypes.cast(k.base() + slot + i, ctypes.POINTER(ctypes.c_uint8))[0] = 0
    kd.check("C6 a zero CID (a legacy slot) is accepted as local", k.f("eve_slot_check", slot) == 1)
    for i in range(16): ctypes.cast(k.base() + slot + i, ctypes.POINTER(ctypes.c_uint8))[0] = saved[i]
    kd.check("C6 restored: checks out again", k.f("eve_slot_check", slot) == 1)
    # the readers resolve through the slot: every key of a 300-entry map reads back its value
    m3 = k.mkmap(300)
    vals = [k.f("hm_get_off", m3, k.box(i)) for i in range(300)]
    kd.check("C6 readers: a 300-entry map answers every key (hm_get_off through eve_slot_child)", all(v > 0 for v in vals), f"{sum(1 for v in vals if v > 0)}/300")
    # a tampered CID in the root's child slot: the reader refuses (fail-stop trap) before reading the wrong memory
    s3 = m3 + ROOT_CHILD
    p = ctypes.cast(k.base() + s3 + 3, ctypes.POINTER(ctypes.c_uint8)); p[0] ^= 0x40
    # the coordinator's ruling 2026-10-13: the fault is the kernel's exception tag (catchable, it names the CID), not the
    # fail-stop `unreachable` of 9ca4f140c — `thrown Wasm exception` here, never a trap
    r = throws(k, "hm_get_off", m3, k.box(7))
    kd.check("C6 readers: a slot whose CID names another page makes the read throw the page fault (not trap)", r == "exc", str(r))
    return kd.ok_all


def c_perf(path):
    k = kd.fresh(path)
    boxes = [k.box(i) for i in range(2000)]
    vals = [k.box(i + 7) for i in range(2000)]
    t0 = time.perf_counter()
    m = k.f("hm_create")
    for i in range(2000): m = k.f("hm_assoc_off", m, boxes[i], vals[i])
    t_build = time.perf_counter() - t0
    t0 = time.perf_counter()
    for _ in range(5):
        for i in range(2000): k.f("hm_get_off", m, boxes[i])
    t_get = (time.perf_counter() - t0) / 5
    v = k.f("vec_create"); t0 = time.perf_counter()
    for i in range(4000): v = k.f("vec_conj_off", v, boxes[i % 2000])
    t_vb = time.perf_counter() - t0
    t0 = time.perf_counter()
    for _ in range(5):
        for i in range(4000): k.f("vec_nth_off", v, i)
    t_vn = (time.perf_counter() - t0) / 5
    print(f"PERF map build 2000: {t_build*1e3:.1f} ms ({t_build/2000*1e6:.1f} us/assoc) | map get 2000: {t_get*1e3:.1f} ms ({t_get/2000*1e6:.2f} us/get) | "
          f"vec conj 4000: {t_vb*1e3:.1f} ms ({t_vb/4000*1e6:.1f} us/conj) | vec nth 4000: {t_vn*1e3:.1f} ms ({t_vn/4000*1e6:.2f} us/nth)")
    return True


def c_perf2(path):
    """in-wasm loops (one call each, so the Python call cost does not swamp the slot read/write): hm_keys / hm_vals over
    a 5,000-entry map (a tree walk reading every child slot + a 5,000-element vector built, writing its slots),
    best of 5 runs each, microseconds per element. (set_seq over a set.vs set left with set.vs: EM0 unit 2.)"""
    k = kd.fresh(path)
    m = k.mkmap(5000)
    out = []
    for name, root in (("hm_keys", m), ("hm_vals", m)):
        best = 1e9
        for _ in range(5):
            t0 = time.perf_counter(); k.f(name, root); best = min(best, time.perf_counter() - t0)
        out.append(f"{name} 5000: {best*1e3:.2f} ms ({best/5000*1e6:.3f} us/elt)")
    print("PERF2 " + " | ".join(out))
    return True



MARK_VPM = 1987079456          # 'vpm ' as program_runtime.vs spells its markers (eve.vs PAGE_MISS_MARK)
PAGE_MAGIC = 0x50414745


PT_ADOPTED_OWNER = 2147483646   # eve.vs: the owner every page header of an adopted region carries (L14 F5)


def as_adopted(data):
    """a page's bytes as this slab holds them once adopted: every page header (at a 64 KiB step: the sub-page sizes are
    64 KiB, 256 KiB, 1 MiB) owned by PT_ADOPTED_OWNER (PHV2_OWNER +44); every other byte as it came"""
    b = bytearray(data)
    for k in range(0, len(b), 65536):
        if int.from_bytes(b[k:k + 4], "little") == PAGE_MAGIC:
            b[k + 44:k + 48] = PT_ADOPTED_OWNER.to_bytes(4, "little")
    return bytes(b)


def wr(k, off, data):
    ctypes.memmove(k.base() + off, data, len(data))


def pages_of(k):
    """every region of k that carries a page header: [(base, its 1 MB of bytes)]"""
    out = []
    for r in range(k.ld(0)):
        b = HEADER + r * REGION
        if k.ld(b) == PAGE_MAGIC:
            out.append((b, mem(k, b, REGION)))
    return out


def root_slot(k, child):
    """a 256-B slot naming child, written the kernel's way (inner, VERSION 2, ACTIVE, then copy_block_sha_to_slot)"""
    s = k.f("alloc_block", 6); assert s > 0
    wr(k, s, b"\0" * 256)
    k.st(s + 16, child); k.st(s + 32, 2); k.st(s + 40, 1)
    k.f("copy_block_sha_to_slot", s, child)
    return s


def throws(k, name, *a):
    """'exc' when the call raises a wasm exception (the page fault), 'trap' on a trap, else the value"""
    try:
        return k.f(name, *a)
    except Exception as e:
        m = str(e)
        return "exc" if "thrown Wasm exception" in m else ("trap:" + m.split("\n")[-2:][0][:80] if "\n" in m else "trap:" + m[:80])


def find_marker(k, cid):
    """the address of a page-fault marker block naming cid, or 0 (a scan of the claimed regions)"""
    pat = MARK_VPM.to_bytes(4, "little")
    for r in range(k.ld(0)):
        b = HEADER + r * REGION
        blob = mem(k, b, REGION)
        i = blob.find(pat)
        while i >= 0:
            if blob[i + 8:i + 24] == cid:
                return b + i
            i = blob.find(pat, i + 1)
    return 0


def c_c6x(path):
    """C6 cross-slab + C18's kernel half: run 1's pages read in another slab through the CID-to-region table; a page that
    is not resident is a CATCHABLE page fault (a wasm exception carrying a marker that names the CID), not a trap."""
    a = kd.fresh(path)
    m = a.mkmap(300)
    v = a.f("vec_create")
    for i in range(70): v = a.f("vec_conj_off", v, a.box(1000 + i))
    sm, sv = root_slot(a, m), root_slot(a, v)
    slot_m, slot_v = mem(a, sm, 256), mem(a, sv, 256)
    pages = pages_of(a)
    kd.check("C6x setup: run 1 has pages and its root slots carry their page CIDs", len(pages) > 1 and slot_m[:16] != b"\0" * 16, f"{len(pages)} pages")
    try:
        b = kd.fresh(path)
        b.f("eve_page_lookup", b.f("alloc_block", 2))
    except Exception as e:
        kd.check("C6x: the page table is exported (eve_page_register / eve_page_lookup / eve_slot_resolve)", False, str(e)[:100])
        return kd.ok_all
    # run 2 with nothing adopted: the root slot names pages this slab does not hold
    s2 = b.f("alloc_block", 6); wr(b, s2, slot_m)
    kd.check("C6x: an absent page resolves to -1 (eve_slot_resolve)", b.f("eve_slot_resolve", s2) == -1)
    r = throws(b, "eve_slot_child", s2)
    kd.check("C6x: reading through a slot whose page is absent throws the page fault (a wasm exception, not a trap)", r == "exc", str(r))
    mk = find_marker(b, slot_m[:16])
    kd.check("C6x: the fault's payload is a 'vpm ' marker naming the CID and the slot", mk > 0 and b.ld(mk + 24) == s2 and b.ld(mk + 4) == int.from_bytes(slot_m[16:20], "little"), f"marker @{mk}")
    # adopt every page of run 1 into fresh regions of run 2
    ok = True
    for base, data in pages:
        nb = b.f("claim_region"); wr(b, nb, data)
        rg = b.f("eve_page_register", nb)   # every page registers, whatever the previous one answered
        ok = ok and rg == nb                 # the base the table holds (round 3: its own, inserted)
    kd.check("C6x: every page of run 1 registers in run 2's table under its CID", ok, f"{len(pages)} pages")
    root = b.f("eve_slot_child", s2)
    kd.check("C6x: the root slot now resolves into an adopted region", root > 0 and root != m and b.ld(root + 256) & 0xff == a.ld(m + 256) & 0xff, f"{root} (run 1: {m})")
    good = 0
    for i in range(300):
        val = b.f("hm_get_off", root, b.box(i))
        if val > 0 and b.ld(val + 16) == i: good += 1
    kd.check("C6x: run 2 reads run 1's 300-entry map back equal through the table (hm_get_off)", good == 300, f"{good}/300")
    s3 = b.f("alloc_block", 6); wr(b, s3, slot_v)
    vr = b.f("eve_slot_child", s3)
    vgood = sum(1 for i in range(70) if b.ld(b.f("vec_nth_off", vr, i) + 16) == 1000 + i)
    kd.check("C6x: and run 1's 70-element vector (vec_nth_off)", vgood == 70, f"{vgood}/70")
    st = b.f("alloc_block", 3); b.f("eve_page_stats", st)
    stats = [b.ld(st + 4 * i) for i in range(6)]
    kd.check("C6x: eve_page_stats counts the entries, the fault and the table hits", stats[0] == len(pages) and stats[2] >= 1 and stats[3] > 0, str(stats))
    # the base64 adoption path the tier rides: a page as text, decoded straight into a region, its CID checked
    c = kd.fresh(path)
    base0, data0 = pages[0]
    import base64
    txt = base64.b64encode(data0)
    t0 = c.f("claim_region"); t1 = c.f("claim_region")
    kd.check("C18 setup: two consecutive regions hold the page's text", t1 == t0 + REGION)
    wr(c, t0, txt)
    want = c.f("alloc_block", 2); wr(c, want, data0[4:20])
    bad = c.f("alloc_block", 2); wr(c, bad, bytes(16))
    kd.check("C18: a page whose CID is not the one asked for is refused (-4)", c.f("eve_page_adopt_b64", t0, len(txt), bad) == -4)
    rb = c.f("eve_page_adopt_b64", t0, len(txt), want)
    kd.check("C18: eve_page_adopt_b64 decodes the text into a region and registers it (owned by no thread)", rb > 0 and mem(c, rb, REGION) == as_adopted(data0) and c.f("eve_page_lookup", want) == rb, str(rb))
    junk = c.f("alloc_block", 3); wr(c, junk, b"!!!!")
    kd.check("C18: text that is not base64 is refused (-2)", c.f("eve_page_adopt_b64", junk, 4, 0) == -2)
    dst = c.f("alloc_block", 14)
    n = c.f("eve_page_b64_chunk", rb, 0, 6144, dst)
    kd.check("C18: eve_page_b64_chunk is the page's base64 (the exporter's half)", n == 8192 and mem(c, dst, n) == base64.b64encode(as_adopted(data0)[:6144]))
    # a tampered CID in a LOCAL slot is now a catchable fault, and so is a reference by content only (inner 0, SHA set)
    k = kd.fresh(path)
    m3 = k.mkmap(40)
    p = ctypes.cast(k.base() + m3 + ROOT_CHILD + 3, ctypes.POINTER(ctypes.c_uint8)); p[0] ^= 0x40
    r = throws(k, "hm_get_off", m3, k.box(7))
    kd.check("C6: a slot whose CID names no page here makes the read THROW the page fault (catchable), not trap", r == "exc", str(r))
    u = k.f("alloc_block", 6); wr(k, u, b"\0" * 256); k.st(u + 32, 2); k.st(u + 40, 1); wr(k, u + 80, b"\x11" * 32)
    kd.check("M2: an unresolved slot (inner 0, ACTIVE, SHA set) is a page fault, not nil", k.f("eve_slot_resolve", u) == -1 and throws(k, "eve_slot_child", u) == "exc")
    e = k.f("alloc_block", 6); wr(k, e, b"\0" * 256)
    kd.check("an empty slot still reads as no child (0)", k.f("eve_slot_child", e) == 0)
    return kd.ok_all


def walk_slots(k, root):
    """every child slot of a kernel map / vec / list root, recursively: [(slot, child)] (the seal inventory, eve.vs)"""
    out = []
    tag = mem(k, root + 256, 1)[0]
    def add(slot):
        ch = k.ld(slot + 16)
        if ch: out.append((slot, ch))
        return ch
    if tag == 0xED or tag == 0xEE:                       # T_MAP / T_SET root
        n = add(root + 261)
        stack = [n] if n else []
        while stack:
            node = stack.pop()
            if mem(k, node + 256, 1)[0] != 0x01: continue  # bitmap node
            bm = k.ld(node + 265); cc = bin(bm & 0xffffffff).count("1")
            for i in range(cc):
                c = add(node + 269 + i * 256)
                if c: stack.append(c)
    return out


def c_m1(path):
    """M1: every slot the kernel writes carries its child's page CID — collection slots and the atom registry's root —
    and every live slot read here has one (a zero CID on a live slot is a red, not an OK). The lazy-seq node and IR node
    rows went with the kernel interpreter (model-migration P0): nothing makes either block any more."""
    k = kd.fresh(path)
    m = k.mkmap(200)
    sl = walk_slots(k, m)
    zero = [s for s, c in sl if mem(k, s, 16) == b"\0" * 16]
    kd.check("M1: every child slot of a 200-entry map carries a page CID", sl and not zero, f"{len(zero)} of {len(sl)} zero")
    return kd.ok_all


def c_c5d(path):
    """C5 defer-leaves-sha-zero: with this thread's defer flag set (eve_defer_seal_set; round 3: a per-thread kernel global,
    no longer header cell 152), a child slot's SHA@80 reads 32 zero
    bytes and its page CID is filled; the parent's own seal is the eager seal of the same content (no content-address
    drift: equal values seal alike whatever the flag), and the flag cleared restores eager slots."""
    k = kd.fresh(path)
    def build(n):
        m = k.mkmap(n)
        v = k.f("vec_create")
        for i in range(70): v = k.f("vec_conj_off", v, k.box(i))
        mv = k.f("hm_assoc_off", k.mkmap(5), k.box(99), v)     # a map whose value is a vector (nested images)
        return m, v, mv
    m0, v0, mv0 = build(40)
    try:
        p0 = k.f("eve_defer_seal_set", 1)
    except Exception as e:
        kd.check("C5 defer: the per-thread flag is set through eve_defer_seal_set", False, str(e)[:80]); return kd.ok_all
    m1, v1, mv1 = build(40)
    p1 = k.f("eve_defer_seal_set", 0)
    kd.check("C5 defer: eve_defer_seal_set answers the previous flag (0, then 1)", p0 == 0 and p1 == 1, f"{p0},{p1}")
    kd.check("C5 defer: header cell 152 is no longer the flag (it stays 0 while the flag is set)", k.ld(152) == 0)
    s1 = slot_report(k, m1 + ROOT_CHILD)
    kd.check("C5 defer: under the flag a map root slot's SHA@80 is 32 zero bytes", s1["sha"] == b"\0" * 32, s1["sha"].hex()[:16])
    kd.check("C5 defer: and its PAGE_CID is still filled (the child's region CID)", s1["cid"] == s1["region_cid"] and s1["cid"] != b"\0" * 16)
    t1 = slot_report(k, v1 + 529)
    kd.check("C5 defer: a vector's trie slot reads zero SHA under the flag too", t1["sha"] == b"\0" * 32 and t1["cid"] != b"\0" * 16)
    kd.check("C5 defer: the map's own seal equals the eager seal of the same content", mem(k, m0 + 80, 32) == mem(k, m1 + 80, 32))
    kd.check("C5 defer: the vector's own seal equals the eager seal", mem(k, v0 + 80, 32) == mem(k, v1 + 80, 32))
    kd.check("C5 defer: a map holding a vector seals equal (images folded on demand at every level)", mem(k, mv0 + 80, 32) == mem(k, mv1 + 80, 32))
    m2, _, _ = build(40)
    s2 = slot_report(k, m2 + ROOT_CHILD)
    kd.check("C5 defer: the flag cleared, slots are eager again", s2["sha"] == s2["child_sha"] and s2["sha"] != b"\0" * 32)
    good = sum(1 for i in range(40) if k.f("hm_get_off", m1, k.box(i)) > 0)
    kd.check("C5 defer: a map built under the flag reads back whole", good == 40, f"{good}/40")
    return kd.ok_all


FRGN = 1313296966          # a region the page table refused (eve.vs _pt_refuse): magic 'FRGN', count 1


def far_region(k):
    """allocate until the bump moves to a fresh region: the next block lands in a page of its own"""
    first = k.f("alloc_block", 2)
    for _ in range(200000):
        b = k.f("alloc_block", 12)
        if region_base(b) != region_base(first):
            return
    raise AssertionError("no region change")


def c_r3(path):
    """round 3 of the L14 audit (B2, F2, F5, F7), kernel-direct"""
    import base64
    a = kd.fresh(path)
    v = a.f("vec_create")
    for i in range(70): v = a.f("vec_conj_off", v, a.box(500 + i))
    far_region(a)
    m = a.f("hm_assoc_off", a.mkmap(30), a.box(99), v)
    sm = root_slot(a, m)
    slot_m = mem(a, sm, 256)
    pages = pages_of(a)
    vpage = region_base(v)
    kd.check("R3 setup: the vector's page is not the map's", vpage != region_base(m) and len(pages) > 1, f"{vpage} {region_base(m)}")
    b = kd.fresh(path)
    s2 = b.f("alloc_block", 6); wr(b, s2, slot_m)
    held = {}
    for base, data in pages:
        if base == vpage: continue
        nb = b.f("claim_region"); wr(b, nb, data)
        held[base] = (nb, b.f("eve_page_register", nb))
    kd.check("R3 F2: eve_page_register answers the base the table holds (its own, on insert)", all(nb == r for nb, r in held.values()), str(list(held.values()))[:80])
    root = b.f("eve_slot_child", s2)
    r = throws(b, "hm_get_off", root, b.box(99))
    kd.check("R3 B2: a get whose VALUE's page is absent throws the page fault (not a stale offset)", r == "exc", str(r))
    vdata = dict(pages)[vpage]
    nv = b.f("claim_region"); wr(b, nv, vdata)
    kd.check("R3 B2: the value's page adopts", b.f("eve_page_register", nv) == nv)
    got = throws(b, "hm_get_off", root, b.box(99))
    good = isinstance(got, int) and got > 0 and region_base(got) == nv and \
        sum(1 for i in range(70) if b.ld(b.f("vec_nth_off", got, i) + 16) == 500 + i) == 70
    kd.check("R3 B2: after the adoption the same get answers the vector (all 70 elements read back)", good, str(got))
    # F2: the same page registered twice answers the first base; adopting a held CID claims nothing
    dup = b.f("claim_region"); wr(b, dup, vdata)
    kd.check("R3 F2: a second registration of a held CID answers the first base", b.f("eve_page_register", dup) == nv, str(b.f("eve_page_lookup", nv + 4)))
    txt = base64.b64encode(vdata)
    t0 = b.f("claim_region"); b.f("claim_region"); wr(b, t0, txt)
    want = b.f("alloc_block", 2); wr(b, want, vdata[4:20])
    n0 = b.ld(0)
    rb = b.f("eve_page_adopt_b64", t0, len(txt), want)
    kd.check("R3 F2: adopting a CID the table holds answers its base and claims no region", rb == nv and b.ld(0) == n0, f"{rb} regions {n0}->{b.ld(0)}")
    # F5: a refused page's region is released (marked FRGN), never left as a leak — and (unit 7) handed to the region free
    # list, whose own region the first push claims (so the count moves by 2 here: the refused region, then the list's)
    bad = b.f("alloc_block", 2); wr(b, bad, bytes(range(16)))
    n1 = b.ld(0)
    rr = b.f("eve_page_adopt_b64", t0, len(txt), bad)
    rel = HEADER + n1 * REGION
    fl = None
    if "region_free_stats" in b.ex:
        o = b.f("alloc_block", 2); b.f("region_free_stats", o); fl = (b.ld(o), b.ld(o + 4)); b.f("free_block_off", o)
    kd.check("R3 F5: a page whose CID is not the one asked for is refused and its region released (FRGN, then onto the free list)",
             rr == -4 and b.ld(rel) == FRGN and (b.ld(0) == n1 + 1 if fl is None else (b.ld(0) == n1 + 2 and fl == (1, 1))),
             f"{rr} magic {b.ld(rel):#x} regions {n1}->{b.ld(0)} free list {fl}")
    # F5: adopted pages are invisible to allocation
    adopted = [nb for nb, _ in held.values()] + [nv]
    hit = 0
    for cls in (2, 3, 4, 5, 6, 8, 10):
        for _ in range(400):
            x = b.f("alloc_block", cls)
            if region_base(x) in adopted: hit += 1
    kd.check("R3 F5: 2,800 allocations after the adoption land in no adopted page", hit == 0, f"{hit} inside")
    # F7: a zero CID on an ACTIVE slot inside an adopted page is a fault; a local legacy slot is not
    zs = root + ROOT_CHILD
    wr(b, zs, bytes(16))
    kd.check("R3 F7: an ACTIVE slot with a zero CID inside an adopted page resolves nowhere (-1) and faults",
             b.f("eve_slot_resolve", zs) == -1 and throws(b, "eve_slot_child", zs) == "exc")
    lm = b.mkmap(10)
    wr(b, lm + ROOT_CHILD, bytes(16))
    kd.check("R3 F7: the same slot in a local page still resolves (a legacy slot)", b.f("eve_slot_resolve", lm + ROOT_CHILD) > 0)
    return kd.ok_all



EVCT = 1413699141          # 'EVCT': an evicted adopted region's magic (eve.vs PT_EVICTED_MAGIC)


def region_stats(k):
    """eve_region_stats: adopted resident, evictions, reloads, registrations, free-list entries, pushes, reuses, refused,
    claimed regions, table entries"""
    o = k.f("alloc_block", 4); k.f("eve_region_stats", o)
    r = [k.ld(o + 4 * i) for i in range(10)]
    k.f("free_block_off", o)
    return dict(zip(["resident", "evictions", "reloads", "regs", "fl", "pushes", "reuses", "refused", "claimed", "entries"], r))


def adopted(k):
    """eve_page_adopted: [(base, seq)] of the adopted pages resident"""
    o = k.f("alloc_block", 14)
    n = k.f("eve_page_adopted", o, 1279)
    r = [(k.ld(o + 8 * i), k.ld(o + 8 * i + 4)) for i in range(min(n, 1279))]
    k.f("free_block_off", o)
    return r


def run1_pages(path, npages):
    """run 1: npages regions, each the page of one class-14 block whose i32 at +16 is its index; [(slot bytes, region)]"""
    a = kd.fresh(path)
    out = []
    last = None
    while len(out) < npages:
        x = a.f("alloc_block", 14); assert x > 0, x
        if region_base(x) == last: continue
        last = region_base(x)
        if a.ld(last) != PAGE_MAGIC: continue
        a.st(x + 16, len(out)); a.st(x + 20, 0x5eed0000 + len(out))
        out.append((mem(a, root_slot(a, x), 256), last))
    return a, out


def c_u7(path):
    import base64
    BOUND = 64
    a, pages = run1_pages(path, 256)
    kd.check("U7 setup: run 1 holds 256 pages, each a class-14 block marked with its index, each slot naming its page's CID",
             len(pages) == 256 and len({p[0][:16] for p in pages}) == 256, f"{len(pages)} pages")
    texts = {}
    def text(i):
        if i not in texts: texts[i] = base64.b64encode(mem(a, pages[i][1], REGION))
        return texts[i]
    b = kd.fresh(path)
    if "eve_region_release" not in b.ex:
        # a kernel without the bound (red-first): every adoption claims a region of its own and nothing can evict one
        t0 = b.f("claim_region"); b.f("claim_region")
        want = b.f("alloc_block", 2); slot = b.f("alloc_block", 6); c0 = b.ld(0)
        for i in range(256):
            wr(b, slot, pages[i][0])
            if b.f("eve_slot_resolve", slot) == -1:
                tx = text(i); wr(b, t0, tx); wr(b, want, pages[i][0][:16]); b.f("eve_page_adopt_b64", t0, len(tx), want)
        kd.check("U7 bound: the regions run 2 claims stay near the bound (64) + its working set, not one per adoption",
                 False, f"no eviction exists (eve_region_release not exported): 256 pages adopted claimed +{b.ld(0) - c0} regions")
        return kd.ok_all
    t0 = b.f("claim_region"); b.f("claim_region")          # the staging text's two regions (a page's base64: 1.4 MB)
    slots = []
    for sl, _ in pages:
        s = b.f("alloc_block", 6); wr(b, s, sl); slots.append(s)
    want = b.f("alloc_block", 2)
    st0 = region_stats(b)
    claimed0 = b.ld(0)
    hist = {"maxres": 0, "bad": 0, "adoptions": 0, "evictions": 0, "landed": []}
    def policy():
        live = sorted(adopted(b), key=lambda e: e[1])
        for base, _ in live[:max(0, len(live) - BOUND)]:
            s = b.f("eve_region_release", base)
            assert s != -1, base
            hist["evictions"] += 1
    def read(i):
        r = b.f("eve_slot_resolve", slots[i])
        if r == -1:                                         # the page fault: the tier (this test) adopts the page
            tx = text(i); wr(b, t0, tx); wr(b, want, pages[i][0][:16])
            got = b.f("eve_page_adopt_b64", t0, len(tx), want)
            assert got > 0, (i, got)
            hist["adoptions"] += 1; hist["landed"].append(got)
            policy()
            r = b.f("eve_slot_resolve", slots[i])
        hist["maxres"] = max(hist["maxres"], region_stats(b)["resident"])
        if r <= 0 or b.ld(r + 16) != i or b.ld(r + 20) != 0x5eed0000 + i: hist["bad"] += 1
    for i in range(256): read(i)
    for i in range(256): read(i)
    st1 = region_stats(b)
    grew = b.ld(0) - claimed0
    print(f"  u7 receipt: adoptions {hist['adoptions']} evictions {st1['evictions']} reloads {st1['reloads']} reuses {st1['reuses']} "
          f"resident max {hist['maxres']} end {st1['resident']} | regions claimed {claimed0} -> {b.ld(0)} (+{grew}) | free list {st1['fl']}")
    kd.check("U7 bound: 256 pages read twice through the table, every marker right", hist["bad"] == 0, f"{hist['bad']} wrong")
    kd.check("U7 bound: the adopted pages resident never pass the bound (<= 64)", hist["maxres"] <= BOUND, str(hist["maxres"]))
    kd.check("U7 bound: evictions > 0 and reloads > 0 (rt-kstat-tier's fields: eve_region_stats)",
             st1["evictions"] > 0 and st1["reloads"] > 0, f"{st1['evictions']} / {st1['reloads']}")
    # every region run 2 claimed during the reads, by what it holds now: an adopted page resident, an evicted one waiting
    # on the 2-epoch gate (steady state: the 2 newest stamps + the one the last eviction made), run 2's own allocator pages
    # (the receipts' blocks), and the table / free list's own regions — the working set besides the bound
    kinds = {"adopted": 0, "evicted": 0, "own": 0, "other": 0}
    for r in range(claimed0, b.ld(0)):
        base = HEADER + r * REGION; mg = b.ld(base)
        if mg == PAGE_MAGIC: kinds["adopted" if b.ld(base + 44) == PT_ADOPTED_OWNER else "own"] += 1
        elif mg == EVCT: kinds["evicted"] += 1
        else: kinds["other"] += 1
    print(f"  u7 regions claimed during the reads: {kinds} (other = the CID table's and the free list's regions)")
    kd.check("U7 bound: the regions run 2 claims are the bound + its working set (<= 64 adopted, <= 3 evicted waiting on the "
             "epoch gate, its own pages and the table / free-list regions), not one per adoption (512)",
             kinds["adopted"] <= BOUND and kinds["evicted"] <= 3 and kinds["own"] + kinds["other"] <= 4 and grew == sum(kinds.values()),
             f"+{grew} regions for {hist['adoptions']} adoptions: {kinds}")
    kd.check("U7 bound: the claims past the bound came from the free list (reuses = adoptions - fresh regions)",
             st1["reuses"] > 0 and st1["reuses"] + grew - 2 >= hist["adoptions"] - 1, f"reuses {st1['reuses']}")
    # a reader PINNED on an epoch keeps the regions it could see out of every claim until it unpins
    e = b.f("retire_begin_read")
    held = sorted(adopted(b), key=lambda x: x[1])[0][0]     # the oldest resident page: the next one the policy releases
    snap = mem(b, held, REGION)
    c1 = b.ld(0); n_pin = len(hist["landed"])
    for i in range(256): read(i)
    kd.check("U7 pin: no adoption while the reader pins lands in the region it could see", held not in hist["landed"][n_pin:],
             f"{len(hist['landed']) - n_pin} adoptions while pinned")
    kd.check("U7 pin: the pinned reader's region was evicted while it pinned (the policy released it)",
             b.ld(held) == EVCT, f"magic {b.ld(held):#x}")
    kd.check("U7 pin: while the reader pins, its region is never handed out again and keeps every byte but the magic word",
             mem(b, held + 4, REGION - 4) == snap[4:], "")
    grew_pinned = b.ld(0) - c1
    print(f"  u7 pin receipt: pinned epoch {e}; regions claimed while pinned +{grew_pinned} (no region evicted after the pin is reusable)")
    kd.check("U7 pin: while pinned, evicted regions wait (claims bump instead: regions claimed > 0)", grew_pinned > 0, f"+{grew_pinned}")
    b.f("retire_end_read", e)
    n_before = len(hist["landed"])
    for i in range(256): read(i)
    kd.check("U7 pin: once the reader unpins, its region is reused for another page", held in hist["landed"][n_before:],
             f"{held} in {len(hist['landed']) - n_before} adoptions")
    kd.check("U7: every marker still right after the pinned and unpinned passes", hist["bad"] == 0, f"{hist['bad']} wrong")
    # eviction refuses what is not a resident adopted page
    own = b.mkmap(5)
    kd.check("U7 evict: a page of this slab's own allocator is never evicted (-1)", b.f("eve_region_evict", region_base(own)) == -1)
    kd.check("U7 evict: an address that is not a region base is refused (-1)", b.f("eve_region_evict", held + 64) == -1)
    live = adopted(b)
    vb = live[0][0]
    kd.check("U7 evict: an evicted region is refused a second time (-1)", b.f("eve_region_evict", vb) > 0 and b.f("eve_region_evict", vb) == -1)
    # a writer that mints a slot for a child it holds in an EVICTED region still writes the page's CID (never a zero CID
    # that would read the region as local after its reuse)
    ws = root_slot(b, vb + 64)
    kd.check("U7 evict: a slot written for a child in an evicted region carries that page's CID", mem(b, ws, 16) == mem(b, vb + 4, 16) and mem(b, ws, 16) != bytes(16),
             mem(b, ws, 16).hex())
    kd.check("U7 evict: that slot resolves nowhere until the page is reloaded (a fault, not the evicted bytes)", b.f("eve_slot_resolve", ws) == -1)
    # the FRGN leak: a refused page's region goes back on the free list and is claimed again
    i0 = 3; tx = text(i0); wr(b, t0, tx)
    bad = b.f("alloc_block", 2); wr(b, bad, bytes(range(16)))
    b.f("retire_epoch_inc"); b.f("retire_epoch_inc"); b.f("retire_epoch_inc")
    fl0 = region_stats(b)["pushes"]
    rr = b.f("eve_page_adopt_b64", t0, len(tx), bad)
    stx = region_stats(b)
    kd.check("U7 FRGN: a refused page (-4) puts its region back on the free list", rr == -4 and stx["pushes"] == fl0 + 1, f"{rr} pushes {fl0}->{stx['pushes']}")
    b.f("retire_epoch_inc"); b.f("retire_epoch_inc")
    c2 = b.ld(0); r0 = stx["reuses"]
    j = next(i for i in range(256) if b.f("eve_slot_resolve", slots[i]) == -1)
    read(j)
    kd.check("U7 FRGN: the next adoption is served from the free list (no region claimed)", b.ld(0) == c2 and region_stats(b)["reuses"] > r0,
             f"regions {c2}->{b.ld(0)}")
    # the retire walker and free_block_off never write into an adopted region
    m = kd.fresh(path)
    mm = m.mkmap(300)
    sm = root_slot(m, mm); slot_m = mem(m, sm, 256)
    mp = pages_of(m)
    c = kd.fresh(path)
    s2 = c.f("alloc_block", 6); wr(c, s2, slot_m)
    for base, data in mp:
        nb = c.f("claim_region"); wr(c, nb, data); c.f("eve_page_register", nb)
    root = c.f("eve_slot_child", s2)
    new = c.f("hm_assoc_off", root, c.box(7), c.box(70000))
    adopted_regions = {x for x, _ in adopted(c)}
    snap = {x: mem(c, x, REGION) for x in adopted_regions}
    k0 = c.counters()
    c.f("retire_epoch_inc")
    # atom-domain Phase 3 Unit B: the retired list (cells 664 / 668) is deleted and a mode-0 diff queues through the tally; a
    # diff that names a new value keeps every node as a candidate (nothing proves an uncounted one unreachable), so a
    # version in adopted pages queues nothing — the refusal (rt_emit's foreign-region arm) is reached only unguarded
    q = c.f("retire_tree_diff", root, new)
    k1 = c.counters()
    kd.check("U7 retire: a diff whose old version lives in adopted pages queues none of their blocks",
             q == 0 and k1["refused"] >= k0["refused"], f"queued {q}; refused {k0['refused']}->{k1['refused']}")
    for _ in range(4): c.f("retire_epoch_inc")
    c.f("tally_flush")   # the sweep is THE TALLY's flush (atom-domain Phase 3 Unit B deleted the retired list)
    leaf = c.f("hm_get_off", root, c.box(9))
    kd.check("U7 retire: free_block_off of a block in an adopted page is refused (0)", leaf > 0 and region_base(leaf) in adopted_regions and c.f("free_block_off", leaf) == 0,
             str(leaf))
    kd.check("U7 retire: after the diff, a sweep and the refused free, every adopted region's bytes are as adopted",
             all(mem(c, x, REGION) == snap[x] for x in adopted_regions), f"{len(adopted_regions)} regions")
    # the per-thread serve depth
    d = [c.f("eve_pm_depth", 1), c.f("eve_pm_depth", 1), c.f("eve_pm_depth", -1), c.f("eve_pm_depth", -1)]
    kd.check("U7 eve_pm_depth: this thread's nested serves count up and down (1 2 1 0)", d == [1, 2, 1, 0], str(d))
    # C12's value window: a region the caller keeps (eve_region_evict, not release) is written again only once
    # eve_region_reusable says no pinned reader can see it
    w = kd.fresh(path)
    slot_w = w.f("claim_region")
    s0 = w.f("alloc_block", 6); wr(w, s0, pages[10][0])
    wr(w, slot_w, as_adopted(mem(a, pages[10][1], REGION)))      # "the host mapped page file k over the window slot"
    kd.check("U7 C12 window: a region the tier mapped is registered under its CID and the slot reads it",
             w.f("eve_page_register", slot_w) == slot_w and w.ld(w.f("eve_slot_resolve", s0) + 16) == 10)
    pin = w.f("retire_begin_read")
    stamp = w.f("eve_region_evict", slot_w)
    kd.check("U7 C12 window: evicting the slot answers its stamp and the slot's page no longer resolves", stamp > 0 and w.f("eve_slot_resolve", s0) == -1, str(stamp))
    for _ in range(4): w.f("retire_epoch_inc")
    kd.check("U7 C12 window: while a reader pins an epoch that could see it, the slot is not reusable (4 epochs later)", w.f("eve_region_reusable", stamp) == 0)
    w.f("retire_end_read", pin)
    kd.check("U7 C12 window: once the reader unpins, the slot is reusable (the window may remap it)", w.f("eve_region_reusable", stamp) == 1)
    wr(w, slot_w, as_adopted(mem(a, pages[11][1], REGION)))
    s1 = w.f("alloc_block", 6); wr(w, s1, pages[11][0])
    kd.check("U7 C12 window: the slot remapped over another page registers and reads that page; the first page faults",
             w.f("eve_page_register", slot_w) == slot_w and w.ld(w.f("eve_slot_resolve", s1) + 16) == 11 and w.f("eve_slot_resolve", s0) == -1)
    return kd.ok_all

def c_u7r2(path):
    """unit 7 round 2 (the unit-7 audit's M1, N3, N6), kernel-direct over the kernel calls a program-runtime guard makes."""
    import base64
    a, pages = run1_pages(path, 24)
    texts = {}
    def text(i):
        if i not in texts: texts[i] = base64.b64encode(mem(a, pages[i][1], REGION))
        return texts[i]

    def setup():
        k = kd.fresh(path)
        t0 = k.f("claim_region"); k.f("claim_region")
        slots = []
        for sl, _ in pages:
            s = k.f("alloc_block", 6); wr(k, s, sl); slots.append(s)
        want = k.f("alloc_block", 2)
        def adopt(i):
            tx = text(i); wr(k, t0, tx); wr(k, want, pages[i][0][:16])
            return k.f("eve_page_adopt_b64", t0, len(tx), want)
        return k, slots, adopt

    # M1: a row whose argument lies in the oldest adopted page P; at the row's entry the policy (pm_tick) evicts P and two
    # more (each eviction advances the epoch); later in the same row a fault adopts another page; the row then reads its
    # argument. The guard's protocol (program_runtime.vs pm_enter / pm_leave): the row pins an epoch first.
    def row(pin):
        k, slots, adopt = setup()
        for i in range(3): assert adopt(i) > 0
        x = k.f("eve_slot_resolve", slots[0])                  # the row's argument: page 0's block (marker 0 at +16)
        P = region_base(x)
        g = k.f("retire_begin_read") if pin and k.ld(148) else -1
        st = [k.f("eve_region_release", region_base(k.f("eve_slot_resolve", slots[i]))) for i in range(3)]   # the policy
        q = adopt(10)                                           # the fault later in the row: page 10 adopted
        got = (k.ld(x + 16), k.ld(x + 20))                      # the retry reads its argument
        if g >= 0: k.f("retire_end_read", g)
        return P, q, got, st
    P, q, got, st = row(False)
    print(f"  u7r2 M1 control (no pin, the d50c9ae guard): argument region {P:#x}, page 10 adopted into {q:#x}, the argument reads "
          f"marker {got[0]} (stamps {st})")
    kd.check("U7R2 M1 control: with no pin the adoption reuses the argument's evicted region and the argument reads ANOTHER "
             "page's bytes (the defect the guard's pin closes; this check proves the test can see it)",
             q == P and got[0] == 10, f"{q:#x} vs {P:#x}, marker {got[0]}")
    P, q, got, st = row(True)
    print(f"  u7r2 M1 pinned (the guard's protocol): argument region {P:#x}, page 10 adopted into {q:#x}, the argument reads marker {got[0]}")
    kd.check("U7R2 M1: a row whose argument page is evicted mid-row by the policy reads its own bytes (the row's pin: page 10 "
             "lands elsewhere, the argument reads marker 0 and its seed)", q != P and got == (0, 0x5eed0000), f"{q:#x} vs {P:#x}, {got}")
    # the first-fault pin: no table at the row's entry (nothing adopted: no pin), the row pins before it adopts; the policy
    # (another thread) evicts that page; the row's next adoption does not land in it
    k, slots, adopt = setup()
    kd.check("U7R2 M1: a slab with no CID-to-region table yet (PAGE_TABLE_ROOT_OFF 148 = 0: the guard takes no pin at entry)",
             k.ld(148) == 0, str(k.ld(148)))
    g = k.f("retire_begin_read")                                # the guard's first fault: pin, then serve
    r0 = adopt(0); x = k.f("eve_slot_resolve", slots[0])
    for i in (1, 2): adopt(i)
    for i in range(3): k.f("eve_region_release", region_base(k.f("eve_slot_resolve", slots[i])))
    q = adopt(11)
    kd.check("U7R2 M1: pinned at its first fault, a row's own adoption is not reused under it by a later eviction",
             q != r0 and k.ld(x + 16) == 0, f"{q:#x} vs {r0:#x}")
    k.f("retire_end_read", g)

    # N3: a refused page's region is reusable at once — no eviction ever made, no epoch advanced
    k, slots, adopt = setup()
    assert adopt(6) > 0                                         # the CID-to-region table's own region claimed first
    tx = text(3); t0b = k.f("claim_region"); k.f("claim_region"); wr(k, t0b, tx)
    bad = k.f("alloc_block", 2); wr(k, bad, bytes(range(16)))
    rr = k.f("eve_page_adopt_b64", t0b, len(tx), bad)
    c0 = k.ld(0); e0 = k.f("retire_epoch_current")
    rok = adopt(4)
    c1 = k.ld(0)                                                # before region_stats' own receipt block is allocated
    st = region_stats(k)
    kd.check("U7R2 N3: a refused page's region (-4) is the next adoption's, with no eviction and no epoch increment since (the "
             "FRGN leak on a slab that never evicts)", rr == -4 and rok > 0 and c1 == c0 and st["reuses"] == 1
             and k.f("retire_epoch_current") == e0, f"refused {rr}, regions {c0}->{c1}, reuses {st['reuses']}")
    g = k.f("retire_begin_read")
    rr = k.f("eve_page_adopt_b64", t0b, len(tx), bad); c0 = k.ld(0)
    rok = adopt(5)
    kd.check("U7R2 N3: ... also while a reader pins (it was never handed an address in the refused region)",
             rr == -4 and rok > 0 and k.ld(0) == c0, f"regions {c0}->{k.ld(0)}")
    k.f("retire_end_read", g)

    # N6: retire_min_safe_epoch's scan once a reader has pinned (the ring exists), under 10,000 evictions: each eviction
    # advances the epoch (retire_epoch_inc), each claim from the free list asks min_safe (eve_region_reusable: the same gate)
    # (round 3, N-D: eve_region_reusable is a PREDICATE and writes nothing; the caller that makes many checks advances the
    # floor — vs.tier's window recycle does it with rt-epoch-swept! of rt-epoch-min-safe, the adoption claim with _pt_min_safe)
    k = kd.fresh(path)
    k.f("retire_end_read", k.f("retire_begin_read"))
    v0 = k.counters()["ring-slots"]
    for i in range(10000):
        k.f("retire_epoch_inc"); k.f("retire_set_last_swept", k.f("retire_min_safe_epoch")); k.f("eve_region_reusable", 0)
    v1 = k.counters()["ring-slots"]
    print(f"  u7r2 N6 receipt: ring slots visited over 10,000 evictions + 10,000 floor advances + 10,000 gate checks: {v1 - v0} ({(v1 - v0) / 10000:.1f} per check)")
    kd.check("U7R2 N6: the gate's scan is bounded when the caller advances the floor (<= 4 ring slots per eviction over 10,000 "
             "evictions, not one per epoch since the last sweep: ~50,000,000)", v1 - v0 <= 40000, str(v1 - v0))
    # N-D (the round-2 audit): the predicate does not advance the floor
    k = kd.fresh(path)
    k.f("retire_end_read", k.f("retire_begin_read"))
    for i in range(5): k.f("retire_epoch_inc")
    f0 = k.ld(468)                                             # RETIRE_LAST_SWEPT_OFF (header-map.vs)
    for st_ in (0, 3, 9): k.f("eve_region_reusable", st_)
    kd.check("U7R2 N-D: eve_region_reusable (a predicate) leaves the sweep floor where it was (RETIRE_LAST_SWEPT_OFF)",
             k.ld(468) == f0 and k.f("retire_epoch_current") > f0, f"floor {f0} -> {k.ld(468)}, epoch {k.f('retire_epoch_current')}")
    # ... and a pinned reader still holds the gate after the floor moved
    g = k.f("retire_begin_read")
    for i in range(10): k.f("retire_epoch_inc"); k.f("eve_region_reusable", 0)
    kd.check("U7R2 N6: a reader pinned before 10 more evictions still holds the gate (a stamp after its pin is not reusable)",
             k.f("eve_region_reusable", g + 1) == 0 and k.f("eve_region_reusable", g - 2) == 1)
    k.f("retire_end_read", g)
    return kd.ok_all


def c_b1(path, rt_path):
    """B1: runtime.wasm linked to the kernel over one memory; an atom minted by runtime_atom, CASed along kcas's path
    (the expected image is atom_deref's copy) and along runtime_cas_BANG, wins on the first try; and the image an atom
    slot carries is the one every writer mints (k_extcid's: zero-fill, inner, version, flags, eve_slot_root)."""
    import wasmtime as w
    k = kd.fresh(path)
    rm = w.Module.from_file(k.engine, rt_path)
    lk = w.Linker(k.engine); lk.allow_shadowing = True
    lk.define(k.store, "env", "memory", k.mem)
    for imp in rm.imports:
        if imp.module == "env": continue
        if imp.name in k.ex:
            lk.define(k.store, imp.module, imp.name, k.ex[imp.name])
        else:
            ty = imp.type
            lk.define_func(imp.module, imp.name, ty, (lambda *a: 0) if not ty.results else (lambda *a: 0))
    rt = lk.instantiate(k.store, rm).exports(k.store)
    v0, v1, v2 = k.box(1), k.box(2), k.box(3)
    a = rt["runtime_atom"](k.store, v0)
    e = k.f("alloc_block", 6)
    k.f("atom_deref", a, e)
    n = k.f("alloc_block", 6); wr(k, n, b"\0" * 256); k.st(n + 16, v0); k.st(n + 32, 2); k.st(n + 40, 1); k.f("eve_slot_root", n, v0)
    kd.check("B1: runtime_atom's slot image is the one k_extcid mints for the same value (runtime.wasm current)", mem(k, e, 256) == mem(k, n, 256))
    # kcas's exact recipe (program_runtime.vs kcas: expected = k_extcid(old), new = k_extcid(new)) on a FRESH runtime_atom
    a2 = rt["runtime_atom"](k.store, v0)
    ex = k.f("alloc_block", 6); wr(k, ex, b"\0" * 256); k.st(ex + 16, v0); k.st(ex + 32, 2); k.st(ex + 40, 1); k.f("eve_slot_root", ex, v0)
    nw = k.f("alloc_block", 6); wr(k, nw, b"\0" * 256); k.st(nw + 16, v1); k.st(nw + 32, 2); k.st(nw + 40, 1); k.f("eve_slot_root", nw, v1)
    kd.check("B1: kcas's exact recipe (expected minted from the value, k_extcid) wins on a fresh runtime_atom, first try", k.f("atom_cas", a2, ex, nw) == 1)
    nn = k.f("alloc_block", 6); wr(k, nn, b"\0" * 256); k.st(nn + 16, v1); k.st(nn + 32, 2); k.st(nn + 40, 1); k.f("eve_slot_root", nn, v1)
    kd.check("B1: kcas's path (expected = atom_deref's copy) wins on the first try", k.f("atom_cas", a, e, nn) == 1)
    try:
        cas = rt["runtime_cas_BANG"]
    except KeyError:
        kd.check("B1: runtime.wasm exports runtime_cas_BANG (built from the current runtime.vs)", False); return kd.ok_all
    kd.check("B1: runtime_cas_BANG wins on the first try against the value kcas wrote", cas(k.store, a, v1, v2) == 1)
    kd.check("B1: runtime_cas_BANG with a stale expected value loses", cas(k.store, a, v1, v0) == 0)
    k.f("atom_deref", a, e)
    kd.check("B1: the atom holds the last value", k.ld(e + 16) == v2)
    return kd.ok_all

if __name__ == "__main__":
    path = sys.argv[1]; which = sys.argv[2:] or ["c4", "c5", "c6", "c6x", "m1", "c5d", "r3", "u7", "u7r2"]
    if "b1" in which:
        i = which.index("b1"); c_b1(path, which[i + 1]); which = which[:i] + which[i + 2:]
    for w in which:
        {"r3": c_r3, "u7": c_u7, "u7r2": c_u7r2, "c4": c_c4, "c5": c_c5, "c6": c_c6, "c6x": c_c6x, "m1": c_m1, "c5d": c_c5d, "perf": c_perf, "perf2": c_perf2}[w](path)
    print("KERNEL-DIRECT-CID:", "PASS" if kd.ok_all else "FAIL")
    sys.exit(0 if kd.ok_all else 1)
