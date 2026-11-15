#!/usr/bin/env python3
"""tier_prefix_xslab.py — vs.tier/page-text's prefix pages adopted and resolved in a second slab (ExtCID v3 Phase B, work
B5; B0's unit of 2026-10-24 11:10 AM ET). Tooling, not product code: python3 with the published `wasmtime` package, the
kernel loader of vs/test/core-census/v3_layout.py (kernel_attestation.py's).

  1. vs/bin/vs compile vs/test/vs/tier_prefix_prog.vs, then the program runs under wasmtime: slab 1 builds a 300-entry
     map and prints every page it holds as page-text exports it (the prefix through its last allocated block).
  2. A second slab — a fresh kernel, its own memory — adopts each page by its CID (eve_page_adopt_b64: the broker's
     path), resolves the root slot (eve_slot_resolve), walks every block the value reaches through the slots, each
     headed block eve_seal_verify'd and its digest the image its parent's slot carries, each value block imaged alike by
     the kernel's own slot_store, and counts the map (hm_count).
  PASS lines, then `TIER-PREFIX: PASS <n>/<n> rows; <pages> pages, <prefix> B of base64 (whole regions: <full> B)`.

usage: python3 vs/test/vs/tier_prefix_xslab.py [<work dir>]     (V3_KERNEL picks another kernel)"""
import base64, os, subprocess, sys, tempfile, importlib.util

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(VS, "test", "core-census", "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
FLAGS = ["-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W", "max-wasm-stack=67108864"]
WHOLE = 4 * ((1048576 + 2) // 3)   # a whole region's base64 text

ROWS = {"n": 0, "fail": 0}
def row(label, ok, detail=""):
    ROWS["n"] += 1
    if not ok: ROWS["fail"] += 1
    print(("PASS " if ok else "FAIL ") + label + ((" -- " + detail) if detail and not ok else ""), flush=True)

def main(argv):
    work = argv[1] if len(argv) > 1 else tempfile.mkdtemp(prefix="tier-prefix-", dir=os.path.join(VS, "..", ".work"))
    work = os.path.abspath(work)
    os.makedirs(work, exist_ok=True)
    wasm = os.path.join(work, "tier_prefix_prog.wasm")
    c = subprocess.run([os.path.join(VS, "bin", "vs"), "compile", os.path.join(HERE, "tier_prefix_prog.vs"), "-o", wasm],
                       cwd=VS, capture_output=True, timeout=3600)
    row("vs compile tier_prefix_prog.vs", c.returncode == 0 and os.path.isfile(wasm), (c.stdout + c.stderr)[-600:].decode("utf-8", "replace"))
    if c.returncode != 0: return finish(0, 0, 0)
    r = subprocess.run(["wasmtime", "run", *FLAGS, "--dir", "%s::/" % work, wasm], capture_output=True, timeout=1800)
    lines = r.stdout.decode("utf-8", "replace").splitlines()
    pages = [l.split() for l in lines if l.startswith("page ")]
    root = [l.split()[1] for l in lines if l.startswith("root ")]
    val = [l.split(None, 2) for l in lines if l.startswith("value ")]
    row("slab 1 printed its pages and the root (rc %s)" % r.returncode, r.returncode == 0 and pages and root and val,
        r.stderr[-600:].decode("utf-8", "replace"))
    if not (pages and root): return finish(0, 0, 0)
    sizes = [len(p[3]) for p in pages if len(p) == 4]
    row("slab 1 exported every page it holds (%d pages)" % len(pages), len(sizes) == len(pages))
    # the page header's class word (alloc.vs page header v2: PHV2 class @20): 0..14 the bitmap classes, 15 the coalescing one
    cls = [int.from_bytes(base64.b64decode(p[3][:64])[20:24], "little") for p in pages if len(p) == 4]
    for want, name in ((lambda c: c <= 14, "bitmap-class"), (lambda c: c == 15, "class-15")):
        ns = [n for n, c in zip(sizes, cls) if want(c)]
        if ns:
            row("every %s page exported as a prefix shorter than its region (%d pages, %d..%d B)" % (name, len(ns), min(ns), max(ns)),
                all(0 < n < WHOLE for n in ns), "whole regions: %d of %d" % (sum(1 for n in ns if n >= WHOLE), len(ns)))
    # slab 2: a fresh kernel adopts every page by CID and resolves the value
    k = L.fresh(os.environ.get("V3_KERNEL", L.KERNEL_WASM))
    STAGE = 2048 * 65536 - 2 * L.G("REGION_SIZE")
    got = []
    for _, cid, _base, text in pages:
        L.put(k, STAGE - 64, bytes.fromhex(cid)); L.put(k, STAGE, text.encode())
        got.append(k.f("eve_page_adopt_b64", STAGE, len(text), STAGE - 64))
    row("slab 2 adopts every prefix page (eve_page_adopt_b64)", all(g > 0 for g in got), str([g for g in got if g <= 0][:4]))
    core = base64.b64decode(root[0])
    slot = k.f("alloc_block", k.f("size_to_class", L.EXTCID_CORE)); L.put(k, slot, core)
    local = k.f("eve_slot_resolve", slot)
    row("slab 2 resolves the root slot (rebased: %d)" % local, local > 0)
    if local <= 0: return finish(len(pages), sum(sizes), len(pages) * WHOLE)
    HEADED = (L.G("T_MAP"), L.G("T_HAMT_NODE_BITMAP"), L.G("T_VEC"), L.G("T_LIST"))
    def headed(c): return L.tag_of(k, c) in HEADED and L.asize(k, c) >= 288 and k.read(c + L.EXTCID_VERSION_OFF, 1)[0] == L.EXTCID_VERSION
    def image_of(c):
        s = k.f("alloc_block", k.f("size_to_class", L.EXTCID_CORE)); k.f("slot_store", s, c)
        out = k.read(s + L.EXTCID_SHA_OFF, 32); k.f("free_block_off", s); return out
    seen, bad, n_h, n_v = set(), [], 0, 0
    stack = [(local, core[32:64])]
    while stack:
        c, band = stack.pop()
        if c in seen: continue
        seen.add(c)
        if headed(c):
            n_h += 1
            if k.f("eve_seal_verify", c) != 1: bad.append("eve_seal_verify(@%d) != 1" % c)
            own = L.own_sha(k, c)
            if band not in (own, L.xor_ee(own)): bad.append("@%d: own SHA is not the parent's image" % c)
            for s in L.slots(k, c):
                if k.read(s, L.EXTCID_CORE) == bytes(L.EXTCID_CORE): continue
                cc = k.f("eve_slot_resolve", s)
                if cc <= 0: bad.append("slot @%d resolves to %d" % (s, cc)); continue
                stack.append((cc, k.read(s + L.EXTCID_SHA_OFF, 32)))
        else:
            n_v += 1
            if image_of(c) != band: bad.append("value block @%d imaged apart from its band" % c)
    row("slab 2 walks the value: %d headed blocks eve_seal_verify 1, %d value blocks imaged alike" % (n_h, n_v),
        not bad and n_h > 0, "; ".join(bad[:3]))
    want = int(val[0][1]) if val else -1
    row("slab 2 counts the map: hm_count %d" % k.f("hm_count", local), k.f("hm_count", local) == want)
    return finish(len(pages), sum(sizes), len(pages) * WHOLE)

def finish(npages, prefix, full):
    ok = ROWS["fail"] == 0 and ROWS["n"] > 0
    print("TIER-PREFIX: %s %d/%d rows; %d pages, %d B of base64 (whole regions: %d B)"
          % ("PASS" if ok else "FAIL", ROWS["n"] - ROWS["fail"], ROWS["n"], npages, prefix, full))
    return 0 if ok else 1

if __name__ == "__main__":
    sys.exit(main(sys.argv))
