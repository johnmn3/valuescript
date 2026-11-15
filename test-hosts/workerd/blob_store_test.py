#!/usr/bin/env python3
"""U1 S4 — the sim's blob store, the VS program workerd/progs/blob_store.vs in
its own workerd (vs_blobstore.start), its blobs files on disk: binary and UTF-8 bodies byte-exact both ways (the
binding fetch's :body-as :b64, U1 S1), HEAD / GET / DELETE of held and missing keys, a request with no signature
refused, keys that would leave the bucket refused with nothing written, CORS, /presign, the request log, and the
blobs surviving a restart of the store. Prints `BLOB-STORE-TEST: checks=13 pass=P fail=F`.
"""
import hashlib
import json
import os
import sys
import urllib.parse

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib
import vs_blobstore


class Checks(hostlib.Checks):
    def done(self):
        sys.stdout.write("BLOB-STORE-TEST: checks=%d pass=%d fail=%d\n" % (self.n, self.n - self.fail, self.fail))
        sys.stdout.flush()
        sys.exit(0 if self.fail == 0 and self.n > 0 else 1)


C = Checks("workerd")
SIG = "?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Expires=300&X-Amz-SignedHeaders=host&X-Amz-Signature=t"


def files(root):
    """every file under root, relative"""
    out = []
    for d, _, fs in os.walk(root):
        out += [os.path.relpath(os.path.join(d, f), root) for f in fs]
    return sorted(out)


def main():
    srv, port = vs_blobstore.start()
    expect = []                                # the store requests made, in order: (method, path)

    def req(method, path, body=None, headers=None, seen=None):
        """one request; `seen` the path the program receives when it is not the path sent"""
        p = seen or urllib.parse.urlsplit(path).path
        if method != "OPTIONS" and p not in ("/_log", "/_log/clear"):
            expect.append((method, p))
        return hostlib.http_bytes(port, path, method, body, headers)

    def disk(key):
        f = os.path.join(srv.blobs, "bkt", key)
        return open(f, "rb").read() if os.path.isfile(f) else None

    try:
        vs_blobstore.Store.log.clear()
        # 1, 2: every byte value, through the presigned URL the store's /presign answers
        data = bytes(list(range(256)) + [(i * 37) % 256 for i in range(44)])
        k1 = hashlib.sha256(data).hexdigest()
        st, _, b = req("POST", "/v1/domains/d1/presign", json.dumps({"keys": [k1], "mode": "write", "ttl": 300}).encode(),
                       {"Content-Type": "application/json"})
        put = json.loads(b)["urls"][k1] if st == 200 else ""
        st, _, b = req("PUT", put[put.index("/bkt/"):] if "/bkt/" in put else "/bkt/" + k1 + SIG, data)
        C.check("1 a presigned PUT of 300 bytes holding all 256 byte values → 200; the file holds those bytes exactly",
                st == 200 and disk(k1) == data, (st, b[:80], (disk(k1) or b"")[:40], srv.stderr_text()[-400:]))
        st, h, b = req("GET", "/bkt/" + k1 + SIG)
        C.check("2 a presigned GET → 200, the same bytes, application/octet-stream",
                st == 200 and b == data and h.get("content-type") == "application/octet-stream", (st, h, b[:40]))
        # 3: the size class of a large page, random bytes (not UTF-8: the :body-b64 path)
        big = os.urandom(200000)
        k3 = hashlib.sha256(big).hexdigest()
        st1, _, _ = req("PUT", "/bkt/" + k3 + SIG, big)
        st2, _, b = req("GET", "/bkt/" + k3 + SIG)
        C.check("3 a 200,000-byte random blob PUT and GET → byte-identical (and the file)",
                st1 == 200 and st2 == 200 and b == big and disk(k3) == big, (st1, st2, len(b)))
        # 4: bytes that are UTF-8 text reach the program as :body — a BOM, non-ASCII, JSON
        text = ("﻿" + json.dumps({"k": "välue ✓ 𝄞", "n": [1, 2, 3]}, ensure_ascii=False)).encode("utf-8")
        k4 = hashlib.sha256(text).hexdigest()
        st1, _, _ = req("PUT", "/bkt/" + k4 + SIG, text)
        st2, _, b = req("GET", "/bkt/" + k4 + SIG)
        C.check("4 a blob whose bytes are valid UTF-8 (a BOM, non-ASCII JSON) → round-trips byte-identical",
                st1 == 200 and st2 == 200 and b == text and disk(k4) == text, (st1, st2, b[:60], (disk(k4) or b"")[:60]))
        # 5, 6: HEAD and GET of held and missing keys
        missing = "0" * 64
        st1, _, b1 = req("HEAD", "/bkt/" + k1 + SIG)
        st2, _, b2 = req("HEAD", "/bkt/" + missing + SIG)
        C.check("5 HEAD of a held key 200, of a missing key 404, no body", st1 == 200 and st2 == 404 and b1 == b"" and b2 == b"",
                (st1, st2, b1, b2))
        st, _, b = req("GET", "/bkt/" + missing + SIG)
        C.check("6 GET of a missing key → 404 NoSuchKey", st == 404 and b"NoSuchKey" in b, (st, b))
        # 7: DELETE
        st1, _, _ = req("DELETE", "/bkt/" + k4 + SIG)
        gone = disk(k4) is None
        st2, _, b = req("DELETE", "/bkt/" + k4 + SIG)
        C.check("7 DELETE → 204 and the file gone; DELETE again → 404 NoSuchKey", st1 == 204 and gone and st2 == 404 and b"NoSuchKey" in b,
                (st1, gone, st2, b))
        # 8: no signature
        k8 = hashlib.sha256(b"unsigned").hexdigest()
        st1, _, b1 = req("PUT", "/bkt/" + k8, b"unsigned")
        st2, _, _ = req("GET", "/bkt/" + k1)
        C.check("8 a request with no X-Amz-Signature → 403 AccessDenied (PUT and GET), nothing written",
                st1 == 403 and st2 == 403 and b"AccessDenied" in b1 and disk(k8) is None, (st1, st2, b1))
        # 9: keys out of the bucket
        before = files(srv.dir)
        # workerd parses the request target as a URL, removing dot segments (%2e%2e too) before the program sees it:
        # /bkt/../x arrives as /x and /bkt/.. as / — not a store path, 404; the key check refuses the rest
        seen = {"/bkt/../x": "/x", "/bkt/%2e%2e/x": "/x", "/bkt/..": "/"}
        bad = {"/bkt/../x": 404, "/bkt/%2e%2e/x": 404, "/bkt/..": 404, "/bkt/a/b": 400, "/bkt/a%2Fb": 400, "/other/" + k1: 404}
        got = {}
        for p in bad:
            got[p], _, _ = req("PUT", p + SIG, b"escape", seen=seen.get(p))
        after = files(srv.dir)
        C.check("9 paths out of the bucket refused: /bkt/a/b and /bkt/a%2Fb 400 InvalidKey, /other/<sha> 404 NoSuchBucket, "
                "/bkt/../x, its %2e%2e form and /bkt/.. 404 (they arrive as /x and /); nothing written anywhere",
                got == bad and before == after, (got, sorted(set(after) - set(before))))
        print("INFO 9: %s" % json.dumps(got))
        # 10: CORS
        st, h, _ = req("OPTIONS", "/bkt/" + k1)
        _, hg, _ = req("GET", "/bkt/" + k1 + SIG)
        C.check("10 OPTIONS → 204 with the four CORS headers; a GET carries Access-Control-Allow-Origin: *",
                st == 204 and h.get("access-control-allow-origin") == "*"
                and h.get("access-control-allow-methods") == "GET, PUT, HEAD, DELETE, POST"
                and h.get("access-control-allow-headers") == "*" and h.get("access-control-max-age") == "86400"
                and hg.get("access-control-allow-origin") == "*", (st, h, hg))
        # 11: presign
        st, _, b = req("POST", "/v1/domains/d1/presign", json.dumps({"keys": ["k1", "k2"], "mode": "write", "ttl": 120}).encode(),
                       {"Content-Type": "application/json"})
        w = json.loads(b) if st == 200 else {}
        st2, _, b2 = req("POST", "/v1/domains/d1/presign", json.dumps({"keys": ["k1"], "mode": "head", "ttl": 120}).encode(),
                         {"Content-Type": "application/json"})
        hd = json.loads(b2) if st2 == 200 else {}

        def shaped(u, k, method):
            s = urllib.parse.urlsplit(u)
            q = urllib.parse.parse_qs(s.query)
            return (s.scheme == "http" and s.netloc == "127.0.0.1:%d" % port and s.path == "/bkt/" + k
                    and q.get("X-Amz-Algorithm") == ["AWS4-HMAC-SHA256"] and q.get("X-Amz-Expires") == ["120"]
                    and q.get("X-Amz-SignedHeaders") == ["host"] and q.get("X-Amz-Signature") == ["standin-" + method])
        C.check("11 POST …/presign {keys [k1 k2] mode write ttl 120} → {urls {k1 k2} ttl 120} on the store's origin, the four "
                "X-Amz-* parameters, PUT; mode head → HEAD",
                w.get("ttl") == 120 and set(w.get("urls", {})) == {"k1", "k2"}
                and all(shaped(u, k, "PUT") for k, u in w["urls"].items())
                and hd.get("ttl") == 120 and shaped(hd.get("urls", {}).get("k1", ""), "k1", "HEAD"), (st, b, st2, b2))
        # 12: the log
        got = [(m, p) for m, p, q in vs_blobstore.Store.log]
        C.check("12 the log names checks 1-11's store requests in order, and not the /_log calls", got == expect,
                [x for x in zip(got, expect) if x[0] != x[1]][:4] or (len(got), len(expect)))
        # 13: restart on the same run directory
        srv.stop()
        srv.start()
        st, _, b = hostlib.http_bytes(port, "/bkt/" + k1 + SIG)
        C.check("13 workerd stopped and started on the same run directory → the blob of check 1 is still served",
                st == 200 and b == data, (st, b[:40]))
    finally:
        srv.shutdown()
    C.done()


main()
