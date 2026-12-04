#!/usr/bin/env python3
"""L14 C1/C2/C8 — vs.net.blob-io inside a Worker (workerd): presigned PUT and GET straight to an object store (never
a /blob/<sha> endpoint), a binary body lossless through src/hosts/cloudflare/wasi.mjs's `fetch` op
(`:body-as :b64`), the SHA index, ciphertext at rest in the store, the SHA address checked on fetch, a 404 thrown.

VSv1 contract: 1b37d45e:src/vs/net/blob_io.js fetchBlob / uploadBlob, src/vs/eve/crypto.js encryptBlob. Runs
workerd/progs/blob_io_worker.vs (built by vs/scripts/build-cf-worker) against the sim's blob store (test/hosts/vs_blobstore.py: workerd/progs/blob_store.vs on workerd).
"""
import hashlib
import json
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import vs_blobstore as blobstore
import hostlib

C = hostlib.Checks("workerd")


def main():
    out = tempfile.mkdtemp(prefix="vs-blobio-")
    w = None
    srv, sport = blobstore.start()
    tamper = hashlib.sha256(b"the original bytes").hexdigest()
    blobstore.Store.objects["bkt/" + tamper] = b"tampered bytes"
    raw = bytes(list(range(256)) + [(i * 37) % 256 for i in range(44)])
    data = hostlib.value_blob(raw)            # a block's wire form: the kernel adopts nothing else (WIRE.md §7)
    rdata = hostlib.value_blob(raw[::-1])
    sha = hashlib.sha256(data).hexdigest()
    esha = hashlib.sha256(rdata).hexdigest()
    try:
        hostlib.build_cf(os.path.join(hostlib.progs("workerd"), "blob_io_worker.vs"), out)
        port = hostlib.free_port()
        env = json.dumps({"STORE_URL": "http://127.0.0.1:%d" % sport, "TAMPER_SHA": tamper})
        cfg = hostlib.capnp(out, port, outbound=True, extra_bindings='(name = "VS_ENV", text = %s),' % json.dumps(env))
        w = hostlib.Workerd(cfg, port, out)
        C.check("workerd is serving", w.wait_ready(), w.stderr_text())
        st, h, body = hostlib.http(port, "/run", timeout=180)
        try:
            r = json.loads(body)
        except ValueError:
            r = {}
        C.check("GET /run answers the blob-io cases", st == 200 and r.get("sha") == sha, (st, body[:300], w.stderr_text()[-600:]))
        C.check("upload-blob PUTs the blob", r.get("put") == "ok", r)
        C.check("the store holds the plaintext bytes exactly (a binary body is lossless through wasi.mjs)",
                blobstore.Store.objects.get("bkt/" + sha) == data, repr(blobstore.Store.objects.get("bkt/" + sha))[:120])
        C.check("fetch-blob reads the blob back equal", r.get("get") is True, r)
        C.check("a second fetch is the SHA index's (no second GET)", r.get("index") is True and
                sum(1 for m, p, q in blobstore.Store.log if m == "GET" and p == "/bkt/" + sha) == 1, [l for l in blobstore.Store.log if l[1] == "/bkt/" + sha])
        stored = blobstore.Store.objects.get("bkt/" + esha)
        C.check("an encrypted blob is stored as ciphertext of the same length", r.get("esha") == esha and stored is not None
                and len(stored) == len(rdata) and stored != rdata, repr(stored)[:80])
        C.check("fetch-blob under the block key decrypts it and checks its address", r.get("enc-get") is True, r)
        C.check("bytes that do not hash to their address are refused (blob hash mismatch)", r.get("tamper") == "refused", r)
        C.check("an absent blob is a 404 thrown, not a value", r.get("missing") == "refused", r)
        C.check("every request was presigned (X-Amz-Signature, X-Amz-Expires) and went to /bkt/<sha>",
                len(blobstore.Store.log) >= 6 and all("X-Amz-Signature" in q and "X-Amz-Expires" in q and p.startswith("/bkt/")
                                                       for m, p, q in blobstore.Store.log if m != "POST"),
                [(m, p, sorted(q)) for m, p, q in blobstore.Store.log][:4])
        C.check("B-creds: the program asked the broker's /presign for its URLs and no request carried a key or a secret",
                any(m == "POST" and p.endswith("/presign") for m, p, q in blobstore.Store.log)
                and all("AKIDEXAMPLE" not in str(q) and "X-Amz-Credential" not in q for m, p, q in blobstore.Store.log),
                [(m, p, sorted(q)) for m, p, q in blobstore.Store.log][:4])
    finally:
        if w:
            w.stop()
        srv.shutdown()
        shutil.rmtree(out, ignore_errors=True)
    C.done()


main()
