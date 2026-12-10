#!/usr/bin/env python3
"""L18 C11 — a program's fetch, KV and Durable Object calls inside a Worker suspend and resume (HOST-11).

VSv1: `.then` chains over js/fetch, KV and DO stubs. On Cloudflare `Atomics.wait` is refused (measured 2026-10-12), so
the wait is a JSPI suspension (wasi.mjs). progs/fetch_kv.vs inside a Worker fetches a local HTTP service, puts and
gets a KV key (a `kvNamespace` binding served by a local KV-protocol service), lists it through vs.cf.kv's client (connect's `list`),
calls a Durable Object stub, and answers
all three results in one response.
"""
import json
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import fixture
import hostlib

C = hostlib.Checks("workerd")


def main():
    out = tempfile.mkdtemp(prefix="vs-async-")
    w = None
    peer, peer_port = fixture.start()
    kv, kv_port, kvh = fixture.start_kv()
    try:
        hostlib.build_cf(os.path.join(hostlib.progs("workerd"), "fetch_kv.vs"), out)
        port = hostlib.free_port()
        env = json.dumps({"PEER_URL": "http://127.0.0.1:%d/hello" % peer_port})
        cfg = hostlib.capnp(out, port, do=True, outbound=True,
                            extra_services='(name = "kv-svc", external = (address = "127.0.0.1:%d", http = ())),' % kv_port,
                            extra_bindings='(name = "KV", kvNamespace = "kv-svc"), (name = "VS_ENV", text = %s),' % json.dumps(env))
        w = hostlib.Workerd(cfg, port, out)
        C.check("workerd is serving", w.wait_ready(), w.stderr_text())
        st, h, body = hostlib.http(port, "/all")
        try:
            r = json.loads(body)
        except ValueError:
            r = {}
        C.check("one response answers all three results", st == 200, (st, body, w.stderr_text()))
        C.check("the outbound fetch resumed with the peer's status and body", r.get("fetch") == "fixture body" and r.get("fetch-status") == 200, r)
        C.check("the KV put and get round-tripped", r.get("kv") == "hello kv" and kvh.store.get("greeting") == b"hello kv", (r, kvh.log))
        C.check("vs.cf.kv connect's `list` answers the page through the facade (the key just put, complete)",
                (r.get("list") or {}).get("names") == ["greeting"] and (r.get("list") or {}).get("complete") is True, (r, w.stderr_text()[:600]))
        C.check("the Durable Object stub call answered", r.get("do") == "the object answers" and r.get("do-status") == 200, r)
        C.check("U1: :as :bytes answers the 256 byte values as a binary", r.get("bytes-get") == "200|true|256|true", r)
        C.check("U1: a binary body goes as its bytes and comes back a binary", r.get("bytes-post") == "200|true|256|true", r)
    finally:
        if w:
            w.stop()
        peer.shutdown()
        kv.shutdown()
        shutil.rmtree(out, ignore_errors=True)
    C.done()


main()
