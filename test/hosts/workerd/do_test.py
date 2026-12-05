#!/usr/bin/env python3
"""L18 C9 — a Durable Object holds a live program; its atoms are the object's state; storage is reachable (HOST-09).

VSv1: an app's Durable Object — an object whose atom lives across requests. Here progs/counter_do.vs
behind vs/hosts/cloudflare/do.mjs in local `workerd` with on-disk, SQLite-backed Durable Object storage:
  * the entry Worker is the program in its Worker role: it picks the object and forwards with host/do-fetch (no wrapper
    routes); three requests answer 1, 2, 3 from one instance (x-instantiations stays 1);
  * a `sql` round trip (create table, insert, select) answers the row;
  * after the object is evicted (workerd restarted on the same storage directory) the program re-reads its state
    from `sql` and the next request answers 4;
  * a program that traps (GET /trap) is answered 500 naming the trap, and the next request is served by a fresh program that
    re-read its count from sql (x-instantiations 2) — the object is not a black hole after a trap (L18 r2 M3);
  * a wait over 30 s (GET /alarm/31000) is the object's alarm: setAlarm, then alarm() answers the program's timer (M5);
  * the program's own alarm (GET /arm/1500: vs.cf.worker/set-alarm!) is delivered as POST /__vs/alarm with no request
    in flight, once;
  * memory bound: DO_MEM_REQUESTS (default 10,000) requests, the instance's memory after the last is at most twice
    its value after request 100 (x-memory-bytes). Needs L04's RE-14 (memory no atom holds is reclaimed). With
    DO_MEM_CENSUS=1 each 1,000th request also reads GET /census and prints the classes whose used blocks moved since the
    last reading (the producer probe of A1);
  * an object idle 35 s has ended its program (do.mjs IDLE_MS: a program is never left suspended in its read, where V8
    would keep its memory for the isolate's life); the next request starts a fresh one that re-read its count.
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


def serve(out, port):
    w = hostlib.Workerd(hostlib.capnp(out, port, do=True), port, out)
    ok = w.wait_ready()
    C.check("workerd is serving (on-disk Durable Object storage)", ok, w.stderr_text())
    return w


def main():
    out = tempfile.mkdtemp(prefix="vs-do-")
    w = None
    try:
        hostlib.build_cf(os.path.join(hostlib.progs("workerd"), "counter_do.vs"), out)
        port = hostlib.free_port()
        w = serve(out, port)
        got = []
        for i in range(3):
            st, h, body = hostlib.http(port, "/count")
            got.append((st, body, h.get("x-instantiations")))
        C.check("three requests answer 1, 2, 3 from one instance", [g[:2] for g in got] == [(200, "1"), (200, "2"), (200, "3")] and
                {g[2] for g in got} == {"1"}, (got, w.stderr_text()))
        st, h, body = hostlib.http(port, "/row")
        try:
            rows = json.loads(body)
        except ValueError:
            rows = None
        C.check("a sql round trip answers the row", st == 200 and rows == [{"id": 1, "body": "hello row"}], (st, body))
        w.stop()
        w = serve(out, port)
        st, h, body = hostlib.http(port, "/count")
        C.check("after eviction the program re-reads its state from sql (the next count is 4)", body == "4", (st, body, w.stderr_text()))
        st, h, body = hostlib.http(port, "/trap")
        C.check("a trapped program is answered 500 with a body naming the trap", st == 500 and "trapped" in body, (st, body))
        st, h, body = hostlib.http(port, "/count")
        C.check("the next request is served by a fresh program that re-read its count (5; x-instantiations 2)",
                st == 200 and body == "5" and h.get("x-instantiations") == "2", (st, body, h, w.stderr_text()[-400:]))
        if os.environ.get("DO_SKIP_ALARM") != "1":
            t0 = time.monotonic()
            st, h, body = hostlib.http(port, "/alarm/31000", timeout=90)
            took = time.monotonic() - t0
            C.check("a wait over 30 s is the object's alarm: answered `alarmed 31000` after the wait (setAlarm, alarm())",
                    st == 200 and body == "alarmed 31000" and 30.5 <= took < 60, (st, body, took, w.stderr_text()[-400:]))
            st, h, body = hostlib.http(port, "/count")
            C.check("the object serves again after the alarm (6)", body == "6", (st, body))
        else:
            C.skip("the object's alarm (a wait over 30 s) and the count after it", 2, "DO_SKIP_ALARM=1")
        # the program's own alarm (vs.cf.worker/set-alarm!, do.mjs timer alarm): no request arrives while it is due, yet
        # the program is handed POST /__vs/alarm — the platform's alarm() delivers it (A5)
        st, h, body = hostlib.http(port, "/arm/1500", timeout=30)
        before = hostlib.http(port, "/alarms", timeout=30)[2]
        time.sleep(4)
        st2, h2, after = hostlib.http(port, "/alarms", timeout=30)
        C.check("the program's own alarm: set by /arm/1500, delivered to the program with no request while it was due (/alarms %s -> %s)" % (before, after),
                st == 200 and body == "armed 1500" and before == "0" and after == "1", (st, body, before, after, w.stderr_text()[-400:]))
        st, h, body = hostlib.http(port, "/alarms", timeout=30)
        C.check("it is delivered once: a later read still answers 1", body == "1", (st, body))
        n = int(os.environ.get("DO_MEM_REQUESTS", "10000"))
        mem100, last_mem, failed = None, None, None
        census = os.environ.get("DO_MEM_CENSUS") == "1"
        prev = None
        for i in range(7, n + 1):
            try:
                st, h, body = hostlib.http(port, "/count", timeout=30)
            except OSError as e:               # a timeout: the program stopped answering
                failed = (i, repr(e))
                break
            if st != 200 or h.get("x-instantiations") != "2":      # a trap is recovered from now (M3): it must not read as a green memory bound
                failed = (i, st, h.get("x-instantiations"), body[:200])
                break
            last_mem = int(h["x-memory-bytes"])
            if i == 100:
                mem100 = last_mem
            if i % 1000 == 0:
                sys.stdout.write("  .. request %d: memory %d bytes\n" % (i, last_mem))
                if census:
                    cst, _, cbody = hostlib.http(port, "/census", timeout=30)
                    cur = json.loads(cbody) if cst == 200 else None
                    if cur and prev:
                        moved = {c: cur[c] - prev[c] for c in range(len(cur)) if cur[c] != prev[c]}
                        sys.stdout.write("  .. census at %d: used blocks moved by class %s\n" % (i, json.dumps(moved)))
                    elif cur:
                        sys.stdout.write("  .. census at %d: used blocks by class %s\n" % (i, json.dumps(cur)))
                    prev = cur
                sys.stdout.flush()
        C.check("no request failed in %d requests" % n, failed is None, (failed, last_mem, w.stderr_text()[-600:]))
        C.check("memory: after %d requests at most twice the memory after request 100 (%s -> %s bytes)" % (n, mem100, last_mem),
                mem100 is not None and last_mem is not None and last_mem <= 2 * mem100, (mem100, last_mem))
        # an idle object's program is ENDED, never left suspended in its read (wasi.mjs A PROGRAM IS NEVER LEFT SUSPENDED;
        # do.mjs IDLE_MS, 30 s): after 35 s with no request the wrapper has closed its stdin and it has exited; the next
        # request starts a fresh program that re-reads its count from sql
        st0, _, c0 = hostlib.http(port, "/count", timeout=30)
        time.sleep(35)
        st, h, body = hostlib.http(port, "/count", timeout=60)
        C.check("an object idle 35 s has ended its program (`vs program ended: idle`); the next request starts a fresh one "
                "that re-read its count (%s -> %s, x-instantiations %s)" % (c0, body, h.get("x-instantiations")),
                st0 == 200 and st == 200 and c0.isdigit() and body == str(int(c0) + 1) and h.get("x-instantiations") == "3"
                and "vs program ended: idle 30000 ms" in w.stderr_text() + "\n".join(l for l in w.lines if l), (st0, c0, st, body, h, w.stderr_text()[-600:]))
    finally:
        if w:
            w.stop()
        shutil.rmtree(out, ignore_errors=True)
    C.done()


main()
