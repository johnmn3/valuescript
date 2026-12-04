"""L15 C24 — the expectations every host's timers_core_test.py holds progs/timers_core.vs to (one program text, one table).
VS_TIMERS_PROG names another program to run in its place: before a builder carrying the core-vars roster lands, the bare
`run-loop!` does not resolve, and the work's verification over a member-linked builder runs a copy spelling the core row
`vs.core/prog--run-loop!--0` (the round-2 report).

Round 3 (the audit's must-fix 6): the cases the plan names and round 2 left out (same-delay order, a cleared timeout never
fires, the arguments after the delay); the proof a wait went through the host's `timer` op is the HOST's count of the
waits it answered (`timer count`, vs.host/timer-waits) — at least MIN_WAITS, one per case that must wait — not the
var-table key alone (which shows the wiring, not the use); the throwing callback's report is checked on every host, read
where that host puts the program's stdout; and the exit hook (must-fix 1): a timer the program sets after `done` and
never drains itself prints `exit-hook:drained` at exit (boot.vs $lk_atexit) — not under a Worker, whose program serves."""
import os

WANT = [
    ("due-order", "[:a :b]", "two timeouts fire in due order, not set order"),
    ("same-delay", "[:x :y]", "two timeouts at the same delay fire in the order they were set"),
    ("cleared", "[:later]", "a cleared timeout never fires"),
    ("args", "[:p :q]", "the arguments after the delay reach the callback"),
    ("nested", "[:outer :inner]", "a timer a callback sets fires in the same loop"),
    ("micro-from-timer", "[:timer :micro :next]", "a microtask queued by a timer runs before the next timer"),
    ("interval", "3", "an interval fires until clearInterval stops it"),
    ("waited", "true", "a 50 ms timeout's callback runs no earlier than 50 ms"),
    ("after-throw", "[:after]", "a throwing callback does not end the loop"),
]
# each case whose timers have a positive delay makes the loop wait at least once (due-order, same-delay, cleared, args,
# nested, interval, waited, after-throw); the measured counts sit above it (the commit body)
MIN_WAITS = 8
REPORT = "Uncaught (timer): boom"
EXIT_LINE = "exit-hook:drained"


def read_lines(p, exit_wait=10):
    """the program's lines through `done`, then (up to exit_wait s) the exit hook's line"""
    lines = []
    for i in range(len(WANT) + 12):
        l = p.wait_line(240, i)
        if l is None:
            break
        lines.append(l)
        if l == "done":
            nxt = p.wait_line(exit_wait, i + 1)
            if nxt is not None:
                lines.append(nxt)
            break
    return lines


def check(C, lines, host, detail, report_text=None, wait_by="timer-op", exit_hook=True):
    """`wait_by`: the wait the loop must have used — "timer-op" under a host announcing the `timer` op family (vs.host's
    timer-wait: the wasmtime bridge, Node, workerd, the browser's DOM page), "poll_oneoff" with none. `report_text`: where
    this host put the program's stdout (the lines themselves when None; a Worker's log; the browser's console).
    `exit_hook`: the program exits after `done` (every host but a Worker, whose program serves)."""
    got = dict(l.split(":", 1) for l in lines if ":" in l and not l.startswith(REPORT))
    for k, v, why in WANT:
        C.check(why, got.get(k) == v, (k, got.get(k), lines, detail))
    C.check("the program saw the host it ran under", got.get("host") == '"%s"' % host, (got.get("host"), detail))
    C.check("the loop waited through %s" % ("the host's `timer` op (vs.host/timer-wait)" if wait_by == "timer-op" else
                                            "WASI poll_oneoff"),
            got.get("wait-by") == '"%s"' % wait_by, (got.get("wait-by"), detail))
    if wait_by == "timer-op":
        try:
            n = int(got.get("timer-waits", ""))
        except ValueError:
            n = None
        C.check("the HOST answered the waits: its `timer count` is at least %d" % MIN_WAITS,
                n is not None and n >= MIN_WAITS, (got.get("timer-waits"), detail))
    else:
        C.check("no host counts a wait (none serves the `timer` op)", got.get("timer-waits") == ":none",
                (got.get("timer-waits"), detail))
    text = "\n".join(lines) if report_text is None else report_text
    C.check("the throwing callback is reported `%s`" % REPORT, REPORT in text, (text[-400:], detail))
    if exit_hook:
        C.check("the exit drains a timer the program never ran the loop for (`%s` after `done`)" % EXIT_LINE,
                "done" in lines and lines[lines.index("done") + 1:] == [EXIT_LINE], (lines[-3:], detail))


def program(hostlib):
    """the program the drivers run: progs/timers_core.vs, or VS_TIMERS_PROG"""
    return os.environ.get("VS_TIMERS_PROG") or os.path.join(hostlib.progs("shared"), "timers_core.vs")
