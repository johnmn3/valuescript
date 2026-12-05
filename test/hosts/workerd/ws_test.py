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
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("workerd")


def main():
    out = tempfile.mkdtemp(prefix="vs-ws-")
    w = None
    try:
        src = hostlib.build_cf_cached(os.path.join(hostlib.progs("workerd"), "ws_hub.vs"))
        for f in os.listdir(src):
            if os.path.isfile(os.path.join(src, f)):
                shutil.copy(os.path.join(src, f), out)
        port = hostlib.free_port()
        w = hostlib.Workerd(hostlib.capnp(out, port, do=True), port, out)
        C.check("workerd is serving", w.wait_ready(), w.stderr_text())

        # H4 on both roles
        r1, r2 = hostlib.http(port, "/random"), hostlib.http(port, "/random")
        C.check("H4: the Worker's `random bytes 16` is 32 hex digits, two draws differ",
                r1[0] == 200 and len(r1[2]) == 32 and all(c in "0123456789abcdef" for c in r1[2]) and r1[2] != r2[2], (r1, r2))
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
        shutil.rmtree(out, ignore_errors=True)
    C.done()


if __name__ == "__main__":
    main()
