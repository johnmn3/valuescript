#!/usr/bin/env python3
"""tier_write_xslab.py — vs.tier/write-pages, the VS page writer (ExtCID v3 Phase B; B0's ruling of 2026-10-24
5:27 PM ET), pinned across slabs. Tooling, not product code: python3 with the published `wasmtime` package and the
kernel loader of vs/test/core-census/v3_layout.py (kernel_attestation.py's).

  1. vs/bin/vs compile vs/test/vs/tier_write_prog.vs (one program, its first argument the step).
  2. w0: a chat-shaped state written whole as page images. eq0, a second VS run over those pages alone: the value its
     root names `=` the state built from nothing.
  3. w1: a third run adopts w0's pages, adds one record (and its nullifier) and writes only the blocks it made (held:
     w0's pages). Its size is measured against eve's writer (8,048-15,456 B a write, B0 11:10 AM ET) and against what
     page-text exports for the same write (vs.merkle/block-pages' pages: what client.wasm posts today). eq1: over w0's
     and w1's pages, the value `=` the new state built from nothing.
  4. A fresh kernel adopts w0's and w1's pages (eve_page_adopt_b64: the broker's path), resolves w1's root slot, and
     walks every block the value reaches: each headed block eve_seal_verify'd and its SHA the image its parent's slot
     carries, each value block imaged alike by the kernel's own slot_store.
  Merkle equality (IMPL-PLAN.md §2.8, the WRITER-EQ row, impl/merkle-eq.d/writer-eq.row): the posted root's digest is
  the client's (w0, w1: the written root slot's image against the digest the value carried before the write); the
  adopted value is `=` and seal-equal to the original (eq0, eq1: its root digest against the value built from nothing);
  no block's digest moves across the address rewrite (the fresh kernel: the adopted root block's own SHA is the client's
  digest, and every block it reaches seal-verifies against its own content and carries the image its parent's slot
  carries — so, digest by digest from the root, every written block's SHA is the one the client sealed).
  PASS lines, then `TIER-WRITE: PASS <n>/<n> rows; w1 <pages> pages, <B> B of base64 (page-text: <B> B)`.

usage: flock ~/.extcid-heavy.lock python3 vs/test/vs/tier_write_xslab.py [<work dir>]     (V3_KERNEL picks another kernel)"""
import base64, os, subprocess, sys, tempfile, importlib.util

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(VS, "test", "core-census", "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
FLAGS = ["-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W", "max-wasm-stack=67108864"]
TENS_OF_KB = 100 * 1024   # the pin's bound: a one-record write's pages are tens of KB of base64, not MB

ROWS = {"n": 0, "fail": 0}
def row(label, ok, detail=""):
    ROWS["n"] += 1
    if not ok: ROWS["fail"] += 1
    print(("PASS " if ok else "FAIL ") + label + ((" -- " + detail) if detail and not ok else ""), flush=True)

def run(wasm, work, step, stdin=b""):
    r = subprocess.run(["wasmtime", "run", *FLAGS, "--dir", "%s::/" % work, wasm, step], input=stdin, capture_output=True,
                       timeout=1800)
    lines = r.stdout.decode("utf-8", "replace").splitlines()
    return r, lines

def written(lines):
    pages = {l.split()[1]: l.split()[2] for l in lines if l.startswith("page ")}
    root = [l.split()[1] for l in lines if l.startswith("root ")]
    size = [l.split()[1:] for l in lines if l.startswith("size ")]
    return pages, (root[0] if root else None), (size[0] if size else None)

def seal_row(step, lines):
    se = [l.split()[1:] for l in lines if l.startswith("seal ")]
    row("%s: the adopted value is seal-equal to the one built from nothing (%s)" % (step, se[0][0][:16] if se else None),
        bool(se) and len(se[0]) == 2 and se[0][0] == se[0][1], str(se[:1]))

def feed(pages, root):
    return ("".join("page %s %s\n" % kv for kv in pages.items()) + "root %s\n" % root).encode()

def main(argv):
    work = argv[1] if len(argv) > 1 else tempfile.mkdtemp(prefix="tier-write-", dir=os.path.join(VS, "..", ".work"))
    work = os.path.abspath(work)
    os.makedirs(work, exist_ok=True)
    wasm = os.path.join(work, "tier_write_prog.wasm")
    c = subprocess.run([os.path.join(VS, "bin", "vs"), "compile", os.path.join(HERE, "tier_write_prog.vs"), "-o", wasm],
                       cwd=VS, capture_output=True, timeout=3600)
    row("vs compile tier_write_prog.vs", c.returncode == 0 and os.path.isfile(wasm), (c.stdout + c.stderr)[-600:].decode("utf-8", "replace"))
    if c.returncode != 0: return finish(None)
    # w0: the state written whole; eq0 reads it back from its pages alone
    r, lines = run(wasm, work, "w0")
    p0, root0, size0 = written(lines)
    d0 = [l.split()[1] for l in lines if l.startswith("digest ")]
    row("w0's posted root digest is the client's (%s)" % (d0[0][:16] if d0 else None),
        bool(d0) and root0 is not None and base64.b64decode(root0)[32:64].hex() == d0[0])
    row("w0 writes the state: %d pages, %s blocks, %s B (rc %s)" % (len(p0), size0 and size0[0], size0 and size0[2], r.returncode),
        r.returncode == 0 and p0 and root0, (r.stdout[-300:] + r.stderr[-600:]).decode("utf-8", "replace"))
    if not (p0 and root0): return finish(None)
    r, lines = run(wasm, work, "eq0", feed(p0, root0))
    eq = [l for l in lines if l.startswith("equal ")]
    row("eq0: a second slab reads w0's pages: %s" % (eq[0] if eq else None), bool(eq) and eq[0].startswith("equal true 40"),
        (r.stdout[-300:] + r.stderr[-600:]).decode("utf-8", "replace"))
    seal_row("eq0", lines)
    # w1: one record over the adopted state, only the new blocks written
    r, lines = run(wasm, work, "w1", feed(p0, root0))
    p1, root1, size1 = written(lines)
    d1 = [l.split()[1] for l in lines if l.startswith("digest ")]
    row("w1's posted root digest is the client's (%s)" % (d1[0][:16] if d1 else None),
        bool(d1) and root1 is not None and base64.b64decode(root1)[32:64].hex() == d1[0])
    whole = [l.split()[1:] for l in lines if l.startswith("whole ")]
    row("w1 writes one record's new blocks: %d pages, %s blocks, %s B of base64 (rc %s)"
        % (len(p1), size1 and size1[0], size1 and size1[2], r.returncode),
        r.returncode == 0 and p1 and root1 and not (set(p1) & set(p0)), (r.stdout[-300:] + r.stderr[-600:]).decode("utf-8", "replace"))
    if not (p1 and root1): return finish(None)
    b64 = int(size1[2])
    row("w1's pages are tens of KB: %d B of base64 (eve's writer: 8,048-15,456 B a write; page-text for the same write: "
        "%s pages, %s B)" % (b64, whole[0][0] if whole else "?", whole[0][1] if whole else "?"), b64 < TENS_OF_KB)
    both = dict(p0); both.update(p1)
    r, lines = run(wasm, work, "eq1", feed(both, root1))
    eq = [l for l in lines if l.startswith("equal ")]
    row("eq1: a second slab reads w0's and w1's pages: %s" % (eq[0] if eq else None), bool(eq) and eq[0].startswith("equal true 41"),
        (r.stdout[-300:] + r.stderr[-600:]).decode("utf-8", "replace"))
    seal_row("eq1", lines)
    # a fresh kernel adopts every page by CID and verifies every block w1's root reaches
    k = L.fresh(os.environ.get("V3_KERNEL", L.KERNEL_WASM))
    STAGE = 2048 * 65536 - 2 * L.G("REGION_SIZE")
    got = []
    for cid, text in both.items():
        L.put(k, STAGE - 64, bytes.fromhex(cid)); L.put(k, STAGE, text.encode())
        got.append(k.f("eve_page_adopt_b64", STAGE, len(text), STAGE - 64))
    row("a fresh kernel adopts every page (eve_page_adopt_b64: %d)" % len(got), all(g > 0 for g in got), str([g for g in got if g <= 0][:4]))
    core = base64.b64decode(root1)
    slot = k.f("alloc_block", k.f("size_to_class", L.EXTCID_CORE)); L.put(k, slot, core)
    local = k.f("eve_slot_resolve", slot)
    row("the kernel resolves w1's root slot (rebased: %d)" % local, local > 0)
    if local <= 0: return finish(b64, whole)
    row("the adopted root block's own SHA is the client's digest", bool(d1) and L.own_sha(k, local).hex() == d1[0],
        "own %s, client %s" % (L.own_sha(k, local).hex()[:16], d1[0][:16] if d1 else None))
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
    row("the kernel walks w1's value: %d headed blocks eve_seal_verify 1, %d value blocks imaged alike" % (n_h, n_v),
        not bad and n_h > 0, "; ".join(bad[:3]))
    return finish(b64, whole)

def finish(b64, whole=None):
    ok = ROWS["fail"] == 0 and ROWS["n"] > 0
    print("TIER-WRITE: %s %d/%d rows; w1 %s B of base64 (page-text: %s B)"
          % ("PASS" if ok else "FAIL", ROWS["n"] - ROWS["fail"], ROWS["n"], b64, whole[0][1] if whole else "?"))
    return 0 if ok else 1

if __name__ == "__main__":
    sys.exit(main(sys.argv))
