#!/usr/bin/env python3
"""P8 (eve's doc/network-atoms/IMPL-PLAN.md §4.4) — a reader that holds only a value's key fetches its blocks BY KEY,
verifies each and reads the value back, on the wasmtime host: run 1 (test-hosts/progs/page_tier.vs, PT_MODE=write)
encodes a 300-entry map into its blocks' wire images (eve.net.codec, WIRE.md §7) and PUTs each to an object-store
stand-in (test-hosts/vs_blobstore.py: the VS store on workerd) by presigned URL, then prints the map's key; run 2 (PT_MODE=read) starts EMPTY with
only that key and reads the map back equal — the tree fetched level by level (vs.base.net.blobs/fetch-tree: a presign call a
level, every block fetched once and checked against its key) and decoded (eve.net.codec); a blob served with one flipped
byte makes the read throw naming its key. Never a /blob/<sha> endpoint; no page-by-ID fetch
(SCOPE §4.2: L14's whole-page fetch was the deviation P8 corrects).

Lane EM6 made the reader eve's and deleted the block tier the reads used to fault through (vs.base.net.pages/block-tier, the
kernel's by-SHA fault); with it went Phase 3 unit 3.2's bound run (a working-set bound over the block pages that tier
adopted): a value read is now decoded whole.

VSv1 contract: 1b37d45e:src/vs/eve/sio.js:713 (a slot resolved by its content address), the network tier's
fetch-on-miss; 0621c9989:src/vs/eve/sio_net.js:726-806 (the sibling scan, here a level's batch).
"""
import hashlib
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import vs_blobstore as blobstore
import hostlib

C = hostlib.Checks("wasmtime")
EE = bytes([0xEE] * 32)


def run(wasm, env):
    envs = []
    for k, v in env.items():
        envs += ["--env", "%s=%s" % (k, v)]
    h = hostlib.Proc([hostlib.VS_TERM, "--bridge"] + envs + [wasm])
    lines = []
    try:
        while True:
            l = h.wait_line(600, len(lines))
            if l is None:
                break
            lines.append(l)
            if l == "done":
                break
    finally:
        h.stop()
    return lines, h.stderr_text()


def keyed(k, body):
    """a blob's bytes hash to its key — or, for a set root (a map-root image, tag 0xED), to its key XOR 0xEE.. (WIRE.md §7)"""
    d = hashlib.sha256(body).digest()
    return d.hex() == k or (body[:1] == b"\xed" and bytes(a ^ b for a, b in zip(d, EE)).hex() == k)


def main():
    srv, port = blobstore.start()
    wasm = hostlib.compile_vs(os.path.join(hostlib.progs("shared"), "page_tier.vs"))
    try:
        out, err = run(wasm, {"STORE_PORT": port, "PT_MODE": "write"})
        root = next((l[5:] for l in out if l.startswith("root:")), None)
        n = next((int(l[6:]) for l in out if l.startswith("blobs:")), 0)
        blobs = {k[4:]: v for k, v in blobstore.Store.objects.items() if k.startswith("bkt/")}
        C.check("run 1 walks the map into blobs, PUTs them and prints its key", n > 1 and root is not None and out[-1:] == ["done"],
                (out[-3:], err[-600:]))
        C.check("every blob is in the store under bkt/<its key>, hashes to that key, by presigned PUT (never /blob/)",
                len(blobs) == n and root in blobs and all(len(k) == 64 and keyed(k, v) for k, v in blobs.items()) and
                all("X-Amz-Signature" in q and p.startswith("/bkt/") for m, p, q in blobstore.Store.log if m in ("PUT", "HEAD")),
                (n, len(blobs)))
        blobstore.Store.log.clear()
        out2, err2 = run(wasm, {"STORE_PORT": port, "PT_MODE": "read", "ROOT": root or ""})
        C.check("run 2, empty but for the key, reads the 300-entry map back equal", "read:equal" in out2, (out2, err2[-600:]))
        gets = [p for m, p, q in blobstore.Store.log if m == "GET"]
        C.check("each block run 2 touched was fetched once, by presigned GET", len(gets) > 1 and len(gets) == len(set(gets)) and
                all("X-Amz-Signature" in q for m, p, q in blobstore.Store.log if m == "GET"), (len(gets), len(set(gets))))
        presigns = [p for m, p, q in blobstore.Store.log if m == "POST" and p.endswith("/presign")]
        C.check("a level is batched: fewer presign calls than blocks fetched", 0 < len(presigns) < len(gets),
                ("presign calls", len(presigns), "GETs", len(gets)))
        k = "bkt/" + (root or "")
        if k in blobstore.Store.objects:
            t = bytearray(blobstore.Store.objects[k])
            i = len(t) // 2
            t[i] ^= 0x01
            blobstore.Store.objects[k] = bytes(t)
        out3, err3 = run(wasm, {"STORE_PORT": port, "PT_MODE": "read", "ROOT": root or ""})
        C.check("a blob served with one flipped byte makes the read throw naming its key",
                any(l.startswith("error:") and (root or "?") in l and "mismatch" in l for l in out3), (out3, err3[-400:]))
        print("INFO blobs %d, run 2: %d GETs, %d presign calls" % (n, len(gets), len(presigns)))
    finally:
        srv.shutdown()
    C.done()


main()
