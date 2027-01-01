#!/usr/bin/env python3
"""G1 H1/H2 and G3 W1-W3, H4 on Cloudflare's runtime: progs/ws_hub.vs as one bundle in local workerd (the Worker and a
SQLite-backed Durable Object, on-disk storage).

  * H2: the Worker program hands every request to the object unchanged (vs.cf.worker/forward-do!): a WebSocket upgrade
    comes back 101 with its socket through the Worker; an ordinary request comes back as the object answered it;
  * H1: two clients on one topic (the object's hibernation tag); a POST /publish reaches both (`ws send-tag`) — the
    publish-to-receive time printed, bar 1 s; a socket's message is one turn of the program's loop (`ws-message`: ping
    answers pong on that socket only); a client's close reaches the program (`ws-close`); a socket of another topic
    receives nothing; an object holding sockets still ends its program idle (do.mjs IDLE_MS), and a socket's next
    message wakes a fresh one;
  * H2, one way: an upgrade the Worker answers with another service's socket (vs.cf.worker/forward-socket!; the other
    service a second workerd of the same bundle): its pushes arrive; it sees the relay's header and none of the client's
    headers, query, messages or close; a client's message closes the socket 1008; its own close reaches the client, and
    the client can come back; a request that is no upgrade is 426, a service that answers no socket, or nothing, 502;
  * H2, to a URL: a request answered with what a URL answers (vs.cf.worker/forward-url!): the method and the body's bytes
    go there with the program's headers and none of the client's; the status, the bytes and the headers come back, changed
    as the program said; a redirect is not followed; three slow ones overlap, and the program answers another request
    meanwhile; a URL that does not answer is 502;
  * W1: the object's own kv honors a put's expiration (an expired key reads nil and is not listed) and keeps one with a
    later expiration; W2: getWithMetadata answers the metadata the put stored;
  * W3: the object's own alarm is read (`timer alarm-get`) and removed (`timer alarm-delete`: it is not delivered);
  * H4: `random bytes` on the Worker and on the object: 32 hex digits, two draws differ.
"""
import json
import os
import shutil
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("workerd")


def run(src, outs, outbound=False):
    """one workerd of the bundle `src`, in a directory of its own (added to outs)"""
    out = tempfile.mkdtemp(prefix="vs-ws-")
    outs.append(out)
    for f in os.listdir(src):
        if os.path.isfile(os.path.join(src, f)):
            shutil.copy(os.path.join(src, f), out)
    port = hostlib.free_port()
    return port, hostlib.Workerd(hostlib.capnp(out, port, do=True, outbound=outbound), port, out)


def settled(port, path, want, tries=50):
    """the text of GET path once it is `want`, else its last text after 5 s"""
    got = None
    for _ in range(tries):
        got = hostlib.http(port, path)[2]
        if got == want:
            break
        time.sleep(0.1)
    return got


def one_way(port, w, src, outs):
    """H2, one way: the Worker on `port` relays sockets of `other`, the service it answers with"""
    oport, other = run(src, outs, outbound=True)
    try:
        C.check("H2 one way: the other service is serving", other.wait_ready(), other.stderr_text())
        relay = "/relay?to=%d&topic=r1" % oport
        mine = {"Cookie": "c=1", "Authorization": "Bearer client", "X-Domain-Id": "other", "Sec-WebSocket-Protocol": "p1"}
        a, b = hostlib.WsClient(port, relay + "&api_key=client", headers=mine), hostlib.WsClient(port, relay)
        C.check("H2 one way: an upgrade answered with the other service's socket: 101 on two sockets",
                (a.status, b.status) == (101, 101), (a.status, b.status, a.buf, w.stderr_text()[-600:]))
        c = hostlib.WsClient(port, relay, headers=mine)
        seen = json.loads(hostlib.http(oport, "/watch-seen")[2]) or {}
        text = json.dumps(seen).lower()
        C.check("H2 one way: the other service sees the relay's header and nothing of the client's request",
                (seen.get("headers") or {}).get("x-relay-key") == "k-of-the-relay" and seen.get("query") == "topic=r1"
                and not any(t in text for t in ("c=1", "client", "other", "p1", "cookie", "authorization")), seen)
        C.check("H2 one way: no answer names the relay's header", "k-of-the-relay" not in a.head + b.head + c.head, a.head)
        st, _, n = hostlib.http(oport, "/publish?topic=r1", method="POST", body="pushed")
        C.check("H2 one way: a push of the other service reaches each client",
                (st, n) == (200, "3") and [s.recv(5) for s in (a, b, c)] == ["pushed"] * 3, (st, n, w.stderr_text()[-400:]))
        a.send("ping")
        got = a.recv(5)
        gone = settled(oport, "/closes", "1")
        C.check("H2 one way: a client's message closes its socket, 1008, and never reaches the other service",
                got is None and a.closed == 1008 and gone == "1" and hostlib.http(oport, "/messages")[2] == "0",
                (got, a.closed, gone, hostlib.http(oport, "/messages")[2]))
        b.close(4001)
        gone = settled(oport, "/closes", "2")
        n = hostlib.http(oport, "/publish?topic=r1", method="POST", body="one left")[2]
        C.check("H2 one way: a client's close closes the other end; the client left still receives",
                (gone, n) == ("2", "1") and c.recv(5) == "one left", (gone, n))
        st = hostlib.http(port, relay)[0]
        d = hostlib.WsClient(port, relay + "&path=/closes")
        C.check("H2 one way: no upgrade asked, 426; an answer that is no socket, 502, its status named and its body not",
                (st, d.status) == (426, 502) and b"answered 200" in d.buf, (st, d.status, d.buf))
        other.stop()
        got = c.recv(10)
        dead = hostlib.WsClient(port, relay)
        C.check("H2 one way: the other service gone, the client's socket closes and a new one is refused, 502",
                got is None and (c.closed is not None or c.s.recv(1) == b"") and dead.status == 502, (got, c.closed, dead.status))
        oport2, other = run(src, outs, outbound=True)
        other.wait_ready()
        e = hostlib.WsClient(port, "/relay?to=%d&topic=r1" % oport2)
        hostlib.http(oport2, "/publish?topic=r1", method="POST", body="back")
        C.check("H2 one way: ... and the client that asks again when it is back receives its pushes",
                e.status == 101 and e.recv(5) == "back", (e.status, w.stderr_text()[-400:]))
        e.close()
    finally:
        other.stop()


class Service(BaseHTTPRequestHandler):
    """the URL forward-url! asks: /echo answers 207 with the request as JSON, /slow after 0.6 s, /bare names no type, /moved 302"""
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        body = self.rfile.read(int(self.headers.get("content-length") or 0))
        if self.path == "/slow":
            time.sleep(0.6)
        out = json.dumps({"method": self.command, "headers": {k.lower(): v for k, v in self.headers.items()}, "body": body.hex()}).encode()
        self.send_response({"/echo": 207, "/moved": 302}.get(self.path, 200))
        for k, v in [("x-theirs", "1"), ("x-kept", "2"), ("Content-Length", str(len(out)))]:
            self.send_header(k, v)
        if self.path == "/moved":
            self.send_header("location", "/echo")
        if self.path != "/bare":
            self.send_header("content-type", "application/json")
        self.end_headers()
        self.wfile.write(out)

    do_POST = do_GET

    def log_message(self, *a):
        pass


def to_url(port, w):
    """H2, to a URL"""
    srv = ThreadingHTTPServer(("127.0.0.1", 0), Service)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    go = "/pass?to=%d&path=" % srv.server_port
    raw = bytes(range(256))
    st, h, data = hostlib.http_bytes(port, go + "/echo", "POST", raw, {"Authorization": "Bearer client", "Cookie": "c=1", "Content-Type": "application/x-raw"})
    seen = json.loads(data) if st == 207 else {}
    C.check("H2 to a URL: the method and the bytes 0..255 arrive, with the program's header and none of the client's",
            (st, seen.get("method"), seen.get("body")) == (207, "POST", raw.hex()) and seen["headers"].get("x-relay-key") == "k-of-the-relay"
            and not any(t in json.dumps(seen["headers"]).lower() for t in ("client", "c=1", "x-raw")), (st, data[:300], w.stderr_text()[-400:]))
    C.check("H2 to a URL: the answer's headers come back, changed as the program said",
            (h.get("x-ours"), h.get("x-kept"), h.get("content-type")) == ("yes", "2", "application/json") and "x-theirs" not in h, h)
    st, h, _ = hostlib.http(port, go + "/bare")
    C.check("H2 to a URL: a header the answer lacks is set, GET", (st, h.get("content-type")) == (200, "text/x-none"), (st, h))
    C.check("H2 to a URL: the relay's header is in no answer", "k-of-the-relay" not in json.dumps(dict(h)), h)
    t0, ends = time.monotonic(), []
    ts = [threading.Thread(target=lambda: ends.append((hostlib.http(port, go + "/slow")[0], time.monotonic() - t0))) for _ in range(3)]
    for t in ts:
        t.start()
    time.sleep(0.25)
    st = hostlib.http(port, "/random")[0]
    mid = time.monotonic() - t0
    for t in ts:
        t.join()
    C.check("H2 to a URL: three calls of 0.6 s overlap, and the program answers another request meanwhile",
            [e[0] for e in ends] == [200] * 3 and max(e[1] for e in ends) < 1.2 and (st, mid < 0.6) == (200, True), (ends, st, mid))
    import http.client
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
    c.request("GET", go + "/moved")
    r = c.getresponse()
    C.check("H2 to a URL: a redirect is handed on, not followed", (r.status, r.getheader("location")) == (302, "/echo"), (r.status, r.getheaders()))
    c.close()
    srv.shutdown()
    srv.server_close()
    st, h, body = hostlib.http(port, go + "/echo")
    C.check("H2 to a URL: nobody there, 502, dressed the same", (st, h.get("x-ours")) == (502, "yes"), (st, h, body))


def main():
    outs = []
    w = None
    try:
        src = hostlib.build_cf_cached(os.path.join(hostlib.progs("workerd"), "ws_hub.vs"))
        port, w = run(src, outs, outbound=True)
        C.check("workerd is serving", w.wait_ready(), w.stderr_text())

        # H4 on both roles
        r1, r2 = hostlib.http(port, "/random"), hostlib.http(port, "/random")
        C.check("H4: the Worker's `random bytes 16` is 32 hex digits, two draws differ",
                r1[0] == 200 and len(r1[2]) == 32 and all(c in "0123456789abcdef" for c in r1[2]) and r1[2] != r2[2], (r1, r2))
        to_url(port, w)
        a, b = hostlib.WsClient(port, "/watch?topic=a1"), hostlib.WsClient(port, "/watch?topic=a1")
        other = hostlib.WsClient(port, "/watch?topic=zz")
        C.check("H2+H1: an upgrade through the Worker (forward-do!) is accepted by the object: 101 on three sockets",
                (a.status, b.status, other.status) == (101, 101, 101), (a.status, b.status, other.status, w.stderr_text()[-600:]))
        st, _, body = hostlib.http(port, "/closes")
        C.check("H2: an ordinary request through the Worker answers as the object answered (GET /closes -> 0)",
                (st, body) == (200, "0"), (st, body))

        # H1: the push
        times = []
        got = []
        for i in range(5):
            t0 = time.monotonic()
            st, _, body = hostlib.http(port, "/publish?topic=a1", method="POST", body="root-changed %d" % i)
            ra = a.recv(5)
            rb = b.recv(5)
            times.append((time.monotonic() - t0) * 1000.0)
            got.append((st, body, ra, rb))
        ok = all(g == (200, "2", "root-changed %d" % i, "root-changed %d" % i) for i, g in enumerate(got))
        sys.stdout.write("  push: publish -> both sockets received, ms: %s (max %.1f)\n" % (
            " ".join("%.1f" % t for t in times), max(times)))
        C.check("H1: a publish reaches both sockets of the tag (send-tag answers 2), each in under 1 s",
                ok and max(times) < 1000.0, (got, times))
        C.check("H1: a socket of another tag received nothing", other.recv(0.5) is None, other.buf)
        a.send("ping")
        C.check("H1: a socket's message is a turn of the program's loop: ping answers pong on that socket",
                a.recv(5) == "pong", w.stderr_text()[-400:])
        b.send("hello")
        C.check("H1: ... and only on that socket (echo:hello to b, nothing to a)", b.recv(5) == "echo:hello" and a.recv(0.5) is None)
        a.close()
        closes = None
        for _ in range(50):
            closes = hostlib.http(port, "/closes")[2]
            if closes == "1":
                break
            time.sleep(0.1)
        C.check("H1: a client's close reaches the program (ws-close: /closes -> 1)", closes == "1", closes)
        st, _, body = hostlib.http(port, "/publish?topic=a1", method="POST", body="after")
        C.check("H1: after a's close the tag reaches one socket", (st, body) == (200, "1") and b.recv(5) == "after", (st, body))
        # an object holding hibernated sockets still ends its program when idle (do.mjs IDLE_MS, 30 s: A PROGRAM IS NEVER
        # LEFT SUSPENDED); the socket stays open on the platform, and its next message wakes a fresh program
        time.sleep(35)
        ended = "vs program ended: idle 30000 ms" in w.stderr_text() + "\n".join(l for l in w.lines if l)
        b.send("ping")
        pong = b.recv(10)
        st, _, body = hostlib.http(port, "/publish?topic=a1", method="POST", body="woken")
        C.check("idle 35 s with a socket open: the program ended (`vs program ended: idle`), the socket stayed open, and "
                "its next message is a turn of a fresh program (ping -> pong; the tag still reaches it)",
                ended and pong == "pong" and (st, body) == (200, "1") and b.recv(5) == "woken",
                (ended, pong, st, body, w.stderr_text()[-600:]))
        b.close()
        other.close()

        one_way(port, w, src, outs)

        # W1 / W2
        now = int(time.time())
        hostlib.http(port, "/kv-put?k=t-old&v=gone&exp=%d" % (now - 5))
        hostlib.http(port, "/kv-put?k=t-new&v=kept&exp=%d&meta=m1" % (now + 3600))
        hostlib.http(port, "/kv-put?k=t-plain&v=plain")
        hostlib.http(port, "/kv-put?k=t-ttl&v=short&ttl=1")
        g_old = json.loads(hostlib.http(port, "/kv-get?k=t-old")[2])
        g_new = json.loads(hostlib.http(port, "/kv-get?k=t-new")[2])
        g_plain = json.loads(hostlib.http(port, "/kv-get?k=t-plain")[2])
        g_ttl = json.loads(hostlib.http(port, "/kv-get?k=t-ttl")[2])
        C.check("W1: a put whose expiration has passed reads nil", g_old == {"value": None, "metadata": None}, g_old)
        C.check("W1+W2: a put with a later expiration and metadata reads its value and the metadata",
                g_new == {"value": "kept", "metadata": {"m": "m1"}}, g_new)
        C.check("W2: a put without metadata answers metadata nil", g_plain == {"value": "plain", "metadata": None}, g_plain)
        C.check("W1: expirationTtl 1 reads its value at once", g_ttl.get("value") == "short", g_ttl)
        time.sleep(2.2)
        g_ttl = json.loads(hostlib.http(port, "/kv-get?k=t-ttl")[2])
        listed = json.loads(hostlib.http(port, "/kv-list?prefix=t-")[2])
        C.check("W1: ... and nil once its TTL has passed", g_ttl == {"value": None, "metadata": None}, g_ttl)
        C.check("W1: a listing names only the unexpired keys", listed == ["t-new", "t-plain"], listed)

        # W3
        hostlib.http(port, "/arm/1500")
        at = hostlib.http(port, "/alarm-at")[2]
        C.check("W3: alarm-get answers the due time (ms since 1970, about 1.5 s out)",
                at.isdigit() and 0 < int(at) - time.time() * 1000 < 3000, at)
        hostlib.http(port, "/disarm")
        at2 = hostlib.http(port, "/alarm-at")[2]
        time.sleep(2.5)
        n = hostlib.http(port, "/alarms")[2]
        C.check("W3: alarm-delete removes it: alarm-get answers nil and it is not delivered", (at2, n) == ("nil", "0"), (at2, n))
        hostlib.http(port, "/arm/800")
        n = "0"
        for _ in range(40):
            time.sleep(0.25)
            n = hostlib.http(port, "/alarms")[2]
            if n == "1":
                break
        C.check("W3: a set alarm is still delivered (POST /__vs/alarm once)", n == "1", n)
        r3, r4 = hostlib.http(port, "/obj-random"), hostlib.http(port, "/obj-random")
        C.check("H4: the object's `random bytes 16` (a forwarded path): 32 hex digits, two draws differ",
                r3[0] == 200 and len(r3[2]) == 32 and all(c in "0123456789abcdef" for c in r3[2]) and r3[2] != r4[2], (r3, r4))
    except Exception as e:  # a build failure is a failed check, named
        C.check("the run completed", False, "%s: %s" % (type(e).__name__, e))
    finally:
        if w:
            w.stop()
        for out in outs:
            shutil.rmtree(out, ignore_errors=True)
    C.done()


if __name__ == "__main__":
    main()
