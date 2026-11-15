"""L13 async-futures: the mesh-leg tests (constraints C1-C17).

run.py calls `register(test, last, needs_check, Invalid)` once; each test compiles progs/<name>.vs, rewires it with
transform.py and runs it on the mesh host, then reads the line the program prints. No worker replays `_start` (L05 C3:
a worker adopts main's globals image), so the line is main's. A test passes only when the line equals
the Clojure/VSv1 answer the program's header names; none of them pins today's behaviour.

The serial halves of the same contracts are vs/test-xfail/async-futures/*_test.vs (`vs test`).
"""
import re

CAT = "M"


def register(test, last, needs_check=None, invalid=Exception):
    def mesh(fx, prog, workers, pat, timeout=120):
        tw = fx.transform(prog)
        # every row here derefs, waits on or resolves a core VFuture on the mesh: the builder's core.vs must CALL its
        # mesh placeholders (run.py needs_check "core-hooks"; L05), else the run cannot reach the mesh at all
        why = needs_check(fx, prog, ("core-hooks",)) if needs_check else None
        if why:
            raise invalid(why)
        rc, so, se, wall = fx.run_mesh(tw, workers, timeout=timeout)
        got = last(pat, so)
        return rc, got, wall, (so[-300:] if got is None else "")

    def want(prog, workers, pat, expected, what, expect_pass=True):
        def run(fx):
            rc, got, wall, tail = mesh(fx, prog, workers, pat)
            ok = rc == 0 and got is not None and got.strip() == expected
            detail = (f"{what}: printed {got!r} (rc={rc}, wall={wall:.1f}s); expected {expected!r}"
                      + (f" -- output tail: {tail!r}" if tail else ""))
            return (ok, detail, {"printed": got})
        return run

    # name, program, workers, line pattern, expected capture, what, expect
    rows = [
        ("l13-c1-future-runs-without-deref", "future_runs", 2, r"runs=\s*(\S+)", "1",
         "a future nobody dereferences still ran on a worker", "pass"),
        ("l13-c2-future-done-then-deref-blocks", "future_done", 2, r"done=\s*(\[.*\])", "[false :x true]",
         "future-done? false at once, deref blocks for the value, future-done? true after", "pass"),
        ("l13-c3-deref-timeout-bounds-the-wait", "deref_timeout", 2, r"deref=\s*(\[.*\])", "[:timeout true]",
         "a 10 ms timeout on a 500 ms body answers the timeout value inside 300 ms", "pass"),
        ("l13-c4-future-cancel-pending", "future_cancel", 2, r"cancel=\s*(\[.*\])", "[true true :cancelled]",
         "cancelling a future that has not started", "pass"),
        ("l13-c6-vfuture-resolve-wakes-waiter", "vfuture_resolve", 2, r"resolved=\s*(\S+)", "99",
         "worker B resolves a bare (vfuture) that worker A waits on", "pass"),
        ("l13-c9-poll-pending-wait-all", "poll_pending", 2, r"poll=\s*(\[.*\])", "[nil nil [1 2]]",
         "poll-any/poll-all answer nil while members are pending; wait-all blocks for the values", "pass"),
        ("l13-c10-wait-any-by-time", "wait_any", 2, r"waitany=\s*(\[.*\])", "[:fast true]",
         "wait-any answers the 50 ms member before the 400 ms one, inside 300 ms", "pass"),
        ("l13-c12-rendezvous-across-threads", "rendezvous", 2, r"sum=\s*(\d+)", "5050",
         "a worker puts 1..100 with >!!, main takes 100 with <!!", "pass"),
        ("l13-c11-offer-to-parked-taker", "offer_parked_taker", 2, r"offer=\s*(\[.*\])", "[true :v]",
         "offer! hands the value to a worker parked in <!! and answers true", "pass"),
        ("l13-c11-close-wakes-parked-taker", "close_wakes_taker", 2, r"close=\s*(\[.*\])", "[nil true :closed]",
         "close! wakes a worker parked in <!! with nil; a later >!! throws", "pass"),
        ("l13-c10-wait-any-woken-by-resolve", "wait_any_resolve", 2, r"waitany-resolve=\s*(\S+)", "99",
         "a resolve on main wakes a worker parked in wait-any on a bare (vfuture)", "pass"),
        ("l13-c4-cancel-running-future", "cancel_running", 2, r"cancel-running=\s*(\[.*\])", "[true true]",
         "cancelling a RUNNING future (Clojure answers true; $vs_vfuture_cancel accepts only states 1 and 6 and the worker "
         "loop ends a task with an unconditional state store -- L05's worker protocol)", "fail"),
        ("l13-c14-named-worker-fixed-routing", "named_worker", 2, r"same=\s*(\S+)", "true",
         "two (in h ...) calls report one worker id (needs L05's per-worker mailbox: no fixed-worker spawn exists)",
         "fail"),
        ("l13-c17-first-future-gslot-zero", "first_future", 2, r"first=\s*(\[.*\])", "[false 7 true]",
         "the first future (gslot 0) answers its value and future-done? goes false to true", "pass"),
        ("l13-p2-future-dispatch-latency", "future_dispatch_latency", 2, r"dispatch=\s*(\[.*\])", "[true :done]",
         "the future call returns before a 500 ms body completes", "pass"),
    ]
    for name, prog, workers, pat, expected, what, expect in rows:
        test(name, CAT, expect)(want(prog, workers, pat, expected, what))

    @test("l13-p1-future-parallel-speedup", CAT, "pass")
    def t_speedup(fx):
        """Carries p1_future_parallel_speedup_test.vs: 8 futures of 250 ms on 4 workers finish inside 0.75 x the 2000 ms
        serial sum, median of 3."""
        walls = []
        for _ in range(3):
            rc, got, wall, tail = mesh(fx, "future_speedup", 4, r"wall-ms=\s*(\d+)")
            if rc != 0 or got is None:
                return (False, f"future_speedup failed (rc={rc}): {tail!r}", {})
            walls.append(int(got))
        walls.sort()
        med = walls[1]
        return (med < 1500, f"wall-ms runs={walls}, median {med} ms; bound 1500 ms (0.75 x 2000 ms serial)",
                {"median_ms": med})
