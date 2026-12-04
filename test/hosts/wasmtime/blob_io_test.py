#!/usr/bin/env python3
"""L14 C1/C2/C8 — vs.net.blob-io runs on the wasmtime host over vs.host/fetch: blobs PUT and GOT by presigned URL straight to an
object store (never a /blob/<sha> endpoint), the SHA address checked on fetch, the SHA index, blob
encryption at rest in the store. The first round's skipped PT-06 x3 / PT-09 / PT-14 x2 contracts, on a host.

VSv1 contract: 1b37d45e:src/vs/net/blob_io.js fetchBlob / uploadBlob / shaIndexLookup, src/vs/eve/crypto.js encryptBlob.
Runs test/hosts/progs/blob_io.vs under vs-term --bridge against the sim's blob store (test/hosts/vs_blobstore.py: workerd/progs/blob_store.vs on workerd).
"""
import hashlib
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import vs_blobstore as blobstore
import hostlib

C = hostlib.Checks("wasmtime")



def main():
    # compiled before the store starts: a failed compile leaves no workerd behind (the store stops only in the
    # try's finally below)
    wasm = hostlib.compile_vs(os.path.join(hostlib.progs("shared"), "blob_io.vs"))
    srv, port = blobstore.start()
    tamper = hashlib.sha256(b"the original bytes").hexdigest()
    blobstore.Store.objects["bkt/" + tamper] = b"tampered bytes"
    raw = bytes(list(range(256)) + [(i * 37) % 256 for i in range(44)])
    data = hostlib.value_blob(raw)            # a block's wire form: the kernel adopts nothing else (WIRE.md §7)
    rdata = hostlib.value_blob(raw[::-1])
    sha = hashlib.sha256(data).hexdigest()
    esha = hashlib.sha256(rdata).hexdigest()
    h = hostlib.Proc([hostlib.VS_TERM, "--bridge", "--env", "STORE_PORT=%d" % port, "--env", "TAMPER_SHA=%s" % tamper, wasm])
    try:
        lines = [h.wait_line(180, i) for i in range(8)]
        C.check("the program's SHA-256 address is the store's", lines[0] == "sha:" + sha, (lines, h.stderr_text()))
        C.check("upload-blob PUTs the blob", lines[1] == "put:ok", lines[1])
        C.check("the store holds the plaintext bytes exactly (a binary body is lossless)", blobstore.Store.objects.get("bkt/" + sha) == data,
                repr(blobstore.Store.objects.get("bkt/" + sha))[:120])
        C.check("fetch-blob reads the blob back equal", lines[2] == "get:equal", lines[2])
        C.check("a second fetch is the SHA index's (no second GET)", lines[3] == "index:hit" and
                sum(1 for m, p, q in blobstore.Store.log if m == "GET" and p == "/bkt/" + sha) == 1,
                [l for l in blobstore.Store.log if l[1] == "/bkt/" + sha])
        stored = blobstore.Store.objects.get("bkt/" + esha)
        C.check("an encrypted blob is stored as ciphertext of the same length", lines[4] == "esha:" + esha and stored is not None
                and len(stored) == len(rdata) and stored != rdata, (lines[4], repr(stored)[:80]))
        C.check("fetch-blob under the block key decrypts it and checks its address", lines[5] == "enc-get:equal", lines[5])
        C.check("bytes that do not hash to their address are refused (blob hash mismatch)", lines[6] == "tamper:refused", lines[6])
        C.check("an absent blob is a 404 thrown, not a value", lines[7] == "missing:404", lines[7])
        C.check("every request was presigned (X-Amz-Signature, X-Amz-Expires) and went to /bkt/<sha>",
                len(blobstore.Store.log) >= 6 and all("X-Amz-Signature" in q and "X-Amz-Expires" in q and p.startswith("/bkt/")
                                                       and not p.startswith("/blob/") for m, p, q in blobstore.Store.log if m != "POST"),
                [(m, p, sorted(q)) for m, p, q in blobstore.Store.log][:4])
        C.check("B-creds: the program asked the broker's /presign for its URLs and no request carried a key or a secret",
                any(m == "POST" and p.endswith("/presign") for m, p, q in blobstore.Store.log)
                and all("AKIDEXAMPLE" not in str(q) and "X-Amz-Credential" not in q for m, p, q in blobstore.Store.log),
                [(m, p, sorted(q)) for m, p, q in blobstore.Store.log][:4])
    finally:
        h.stop()
        srv.shutdown()
    C.done()


main()
