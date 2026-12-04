#!/usr/bin/env python3
"""pty_repl_test.py — the VS REPL end to end on real pseudo-terminals: vs/repl/vs-repl over the engine.

    python3 vs/repl/test/pty_repl_test.py [-v] [-k PATTERN] [--transcript FILE]

Compiles vs/repl/repl.vs once (vs/bin/vs compile; or PROGRAM=<repl.wasm>), then drives the vs-repl host on a pty the
test owns, with the terminal layer's VT100 screen model (vs/term/test/pty_test.py, loaded as a module): keystrokes in
as bytes, assertions on what the screen shows. The pipe tests run the same host over pipes (no prompt, no escape).

Summary line: PTY-REPL: tests=N pass=P fail=F; exit 0 only when F = 0. Python 3 standard library only.
"""
import importlib.machinery
import importlib.util
import os
import signal
import subprocess
import sys
import tempfile
import time
import traceback

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.realpath(__file__))
VSROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
HOST = os.path.join(VSROOT, "src", "repl", "vs-repl")


def _load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, path)
    spec = importlib.util.spec_from_loader(name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


pt = _load("pty_test", os.path.join(VSROOT, "src", "term", "test", "pty_test.py"))
pt.PROMPT = "user=> "
UP = pt.UP

PROGRAM = None
TMP = None


def argv():
    return [HOST, "--engine", PROGRAM]


def start(env=None, rows=24, cols=100):
    e = {"VS_REPL_HISTORY": os.path.join(TMP, "history-%d" % time.monotonic_ns())}
    e.update(env or {})
    s = pt.Session(argv(), rows, cols, env=e)
    s.prompt(timeout=30)
    return s


def ev(s, text, expect, timeout=10.0):
    """types an input, presses Enter, waits for `expect` on the screen and a fresh prompt"""
    s.send(text.encode() + b"\r")
    s.expect_text(expect, timeout)
    s.prompt(timeout)


def flat(sc):
    """the screen's rows joined without line breaks: a long value wraps, and a wrapped row is full width"""
    return "".join(sc.line(r) for r in range(sc.rows))


def expect_flat(s, text, timeout=10.0):
    s.expect(lambda sc: text in flat(sc), timeout, repr(text))


def lines_after(s, text):
    """the screen lines after the last line that shows `text`"""
    ls = s.screen.text().split("\n")
    i = max(k for k, ln in enumerate(ls) if text in ln)
    return ls[i + 1:]


# ── the tests ───────────────────────────────────────────────────────────────────────────────────────────────────

def test_def_then_use():
    s = start()
    try:
        ev(s, "(def x 1)", "#'user/x")
        ev(s, "x", "\n1\n")
        assert lines_after(s, "user=> x")[0] == "1"
    finally:
        s.close()


def test_star1_recall():
    s = start()
    try:
        ev(s, "(+ 20 22)", "42")
        ev(s, "(inc *1)", "43")
        ev(s, "[*1 *2]", "[43 42]")
    finally:
        s.close()


def test_malformed_input_survives():
    s = start()
    try:
        ev(s, "(let [a])", "Syntax error compiling: malformed let form")
        ev(s, "#=(+ 1 2)", "Unsupported reader macro #=")
        ev(s, "{:a}", "Map literal must contain an even number of forms")
        ev(s, "(nope 1)", "Unable to resolve symbol: nope in this context")
        ev(s, "(+ 1 1)", "\n2\n")
    finally:
        s.close()


def test_an_exception_prints_and_the_session_continues():
    s = start()
    try:
        ev(s, '(throw (ex-info "boom" {:a 1}))', "Execution error: boom")
        assert "{:a 1}" in s.screen.text()
        ev(s, "(ex-message *e)", '"boom"')
    finally:
        s.close()


def test_println_output_comes_before_the_value():
    s = start()
    try:
        ev(s, '(do (println "a") (println "b") :done)', ":done")
        assert lines_after(s, "(do (println")[:3] == ["a", "b", ":done"], s.screen.text()
    finally:
        s.close()


def test_multi_line_form():
    s = start()
    try:
        s.send(b"(+ 1\r")
        s.pump(0.3)
        s.send(b"   2)\r")
        s.expect_text("\n3\n")
        s.prompt()
    finally:
        s.close()


def test_ctrl_c_while_idle_cancels_the_line():
    s = start()
    try:
        s.send(b"(+ 1 2")
        s.expect_input("(+ 1 2")
        s.send(b"\x03")
        s.prompt()
        ev(s, "(+ 2 2)", "\n4\n")
        assert "rebuilt" not in s.screen.text()
    finally:
        s.close()


def test_ctrl_c_while_busy_rebuilds_the_session():
    s = start()
    try:
        ev(s, "(def x 5)", "#'user/x")
        ev(s, "(defn f [n] (* n 2))", "#'user/f")
        s.send(b"(loop [i 0] (recur (inc i)))\r")
        s.pump(1.0)
        s.send(b"\x03")
        s.expect_text(";; interrupted", 10)
        s.expect_text(";; session rebuilt (2 inputs replayed", 20)
        s.prompt()
        ev(s, "(f x)", "\n10\n")
    finally:
        s.close()


def test_settings_survive_a_rebuild():
    """OUTPUT-CONTROL.md §7: the set! is journaled like any input, so C-c's rebuild keeps the setting"""
    s = start()
    try:
        ev(s, "(set! *print-length* 2)", "\n2\n")
        s.send(b"(loop [i 0] (recur (inc i)))\r")
        s.pump(1.0)
        s.send(b"\x03")
        s.expect_text(";; session rebuilt (1 input replayed", 20)
        s.prompt()
        ev(s, "(range 5)", "(0 1 ...)")
    finally:
        s.close()


def test_sigint_to_the_host_while_busy_rebuilds():
    s = start()
    try:
        ev(s, "(def y 7)", "#'user/y")
        s.send(b"(loop [i 0] (recur (inc i)))\r")
        s.pump(1.0)
        os.kill(s.pid, signal.SIGINT)
        s.expect_text(";; session rebuilt (1 input replayed", 20)
        s.prompt()
        ev(s, "y", "\n7\n")
    finally:
        s.close()


def test_a_trap_rebuilds_the_session():
    """unbounded recursion exhausts the wasm stack: a trap, which nothing inside wasm catches"""
    s = start()
    try:
        ev(s, "(def z 9)", "#'user/z")
        ev(s, "(defn deep [n] (deep (inc n)))", "#'user/deep")
        s.send(b"(deep 0)\r")
        s.expect_text("wasm trap: call stack exhausted", 60)
        s.expect_text(";; session rebuilt (2 inputs replayed", 20)
        s.prompt()
        ev(s, "z", "\n9\n")
        assert "backtrace" not in s.screen.text()
    finally:
        s.close()


def test_history_persists_across_sessions():
    hist = os.path.join(TMP, "history-persist")
    s = start({"VS_REPL_HISTORY": hist})
    try:
        ev(s, "(+ 40 2)", "42")
        s.send(b"\x04")
        assert s.wait_exit() == 0
    finally:
        s.close()
    s = start({"VS_REPL_HISTORY": hist})
    try:
        s.send(UP)
        s.expect_input("(+ 40 2)")
    finally:
        s.close()


def test_quit():
    s = start()
    try:
        s.send(b":quit\r")
        assert s.wait_exit() == 0
    finally:
        s.close()


def test_completion_of_a_session_var():
    s = start()
    try:
        ev(s, "(def my-unique-value 3)", "#'user/my-unique-value")
        s.send(b"(inc my-uniq\t")
        s.expect_input("(inc my-unique-value")
        s.send(b")\r")
        s.expect_text("\n4\n")
    finally:
        s.close()


def test_doc_shows_the_docstring_and_arglists():
    s = start()
    try:
        ev(s, '(defn sq "Square." [n] (* n n))', "#'user/sq")
        ev(s, "(doc sq)", "Square.")
        assert "([n])" in s.screen.text()
    finally:
        s.close()


def test_require_from_the_project_source_mid_session():
    root = tempfile.mkdtemp(prefix="proj-", dir=TMP)
    os.makedirs(os.path.join(root, "src", "demo"))
    with open(os.path.join(root, "src", "demo", "util.vs"), "w") as f:
        f.write('(ns demo.util)\n(defn twice "Doubles." [x] (* 2 x))\n')
    s = start({"VS_REPL_ROOT": root})
    try:
        ev(s, "(def before 1)", "#'user/before")
        ev(s, "(require '[demo.util :as u])", "nil")
        ev(s, "(u/twice 21)", "\n42\n")
        ev(s, "(doc u/twice)", "Doubles.")
    finally:
        s.close()


def test_ns_switch_changes_the_prompt():
    s = start()
    try:
        s.send(b"(ns scratch.pad)\r")
        s.expect_text("scratch.pad=>")
        s.send(b"(def q 2)\r")
        s.expect_text("#'scratch.pad/q")
        s.send(b"(in-ns 'user)\r")
        s.prompt()
        ev(s, "scratch.pad/q", "\n2\n")
    finally:
        s.close()


def test_the_terminal_is_restored_on_exit():
    s = start()
    try:
        s.send(b"\x04")
        assert s.wait_exit() == 0
        assert s.raw.endswith(b"\x1b[?2004l") or b"\x1b[?2004l" in s.raw[-64:]
    finally:
        s.close()


# ── pipes: no editor, no marks ──────────────────────────────────────────────────────────────────────────────────

def run_pipe(stdin_bytes, env=None):
    p = subprocess.run(argv(), input=stdin_bytes, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60,
                       env=dict(os.environ, **(env or {})))
    return p.returncode, p.stdout.decode(errors="replace"), p.stderr.decode(errors="replace")


def test_piped_stdin_results_one_per_line():
    rc, out, _ = run_pipe(b"(def x 1)\nx\n(+ x 1)\n(nope)\n(* 6 7)\n")
    assert rc == 0, rc
    assert "\x1b" not in out and "user=>" not in out, repr(out)
    assert out.splitlines() == ["#'user/x", "1", "2",
                                "Syntax error compiling: Unable to resolve symbol: nope in this context", "42"], out


def test_piped_stdin_multi_line_forms():
    rc, out, _ = run_pipe(b"(defn f [n]\n  (* n 3))\n(f 3)\n")
    assert rc == 0 and out.splitlines() == ["#'user/f", "9"], out


def test_git_deps_on_disk_load_and_unfetched_ones_are_named():
    """ruling 7: deps.edn git coordinates already fetched (~/.gitlibs) are on the classpath; the rest are named"""
    home = tempfile.mkdtemp(prefix="home-", dir=TMP)
    proj = tempfile.mkdtemp(prefix="proj-", dir=TMP)
    lib = os.path.join(home, ".gitlibs", "libs", "acme", "strs", "abc123")
    os.makedirs(os.path.join(lib, "src", "acme"))
    with open(os.path.join(lib, "deps.edn"), "w") as f:
        f.write("{:paths []}\n")
    with open(os.path.join(lib, "src", "acme", "strs.vs"), "w") as f:
        f.write('(ns acme.strs)\n(defn shout [s] (str s "!"))\n')
    with open(os.path.join(proj, "deps.edn"), "w") as f:
        f.write('{:paths ["src"] :deps {acme/strs {:git/url "https://example.invalid/s" :git/sha "abc123"}'
                ' other/lib {:git/url "https://example.invalid/o" :git/sha "fff999"}}}\n')
    rc, out, _ = run_pipe(b"(require '[acme.strs :as a])\n(a/shout \"hi\")\n(require 'other.lib)\n",
                          env={"HOME": home, "VS_REPL_ROOT": proj})
    lines = out.splitlines()
    assert rc == 0 and lines[:2] == ["nil", '"hi!"'], out
    assert "git deps not fetched" in lines[2] and "other/lib@fff999" in lines[2], out


def test_a_vs_library_namespace_loads_from_source():
    """the hosts put vs/src on the classpath: the line editor's own source loads (it calls a def 55 lines before
    defining it — a file loads as the compiler compiles it) and runs (.charCodeAt is a VS method)"""
    rc, out, _ = run_pipe(b"(require '[vs.term.lineedit :as le])\n(le/balanced? \"(a (b)\")\n(le/balanced? \"(a)\")\n")
    assert rc == 0 and out.splitlines() == ["nil", "false", "true"], out


def test_an_infinite_seq_prints_the_marker_and_the_prompt_returns():
    """OUTPUT-CONTROL.md: (range) prints at most *output-limit* bytes, then the marker; the prompt is live after"""
    s = start()
    try:
        t0 = time.time()
        s.send(b"(range)\r")
        expect_flat(s, "[output truncated at 65536 bytes]", 30)
        s.prompt(15)
        assert time.time() - t0 < 30
        assert flat(s.screen).count("output truncated") == 1
        ev(s, "(+ 1 1)", "\n2\n")
    finally:
        s.close()


def test_print_length_set_mid_session():
    s = start()
    try:
        ev(s, "(set! *print-length* 3)", "\n3\n")
        ev(s, "(range)", "(0 1 2 ...)")
        ev(s, "[(range) [1 2 3 4] (sorted-map :a 1 :b 2 :c 3 :d 4)]", "[(0 1 2 ...) [1 2 3 ...] {:a 1, :b 2, :c 3, ...}]")
    finally:
        s.close()


def test_output_cap_marker_once_then_a_live_prompt():
    """OUTPUT-CONTROL.md §5.2: at the limit the marker, once, then the evaluation is stopped — its error and a live
    prompt at once, even for a loop of a billion iterations"""
    s = start()
    try:
        ev(s, "(set! *output-limit* 200)", "\n200\n")
        t0 = time.time()
        s.send(b"(dotimes [i 1000000000] (println i))\r")
        expect_flat(s, "[output truncated at 200 bytes]", 30)
        expect_flat(s, "Execution error: output limit reached", 30)
        s.prompt(30)
        assert time.time() - t0 < 30
        assert flat(s.screen).count("output truncated") == 1, s.screen.text()
        ev(s, "(+ 2 2)", "\n4\n")
    finally:
        s.close()


def test_a_require_that_prints_past_the_limit_is_stopped():
    """the abort carries through `require`: the requiring evaluation is stopped, the namespace is not marked loaded"""
    root = tempfile.mkdtemp(prefix="proj-", dir=TMP)
    os.makedirs(os.path.join(root, "src", "chatty"))
    with open(os.path.join(root, "src", "chatty", "core.vs"), "w") as f:
        f.write('(ns chatty.core)\n(dotimes [i 100000] (println i))\n(def ok 1)\n')
    s = start({"VS_REPL_ROOT": root})
    try:
        ev(s, "(set! *output-limit* 100)", "\n100\n")
        s.send(b"(require 'chatty.core)\r")
        expect_flat(s, "Execution error: output limit reached", 30)
        s.prompt(30)
        assert flat(s.screen).count("output truncated") == 1, s.screen.text()
        ev(s, "(set! *output-limit* nil)", "\nnil\n")
        ev(s, "(+ 1 1)", "\n2\n")
    finally:
        s.close()


def test_pr_str_of_an_infinite_seq_answers():
    """OUTPUT-CONTROL.md §2 (a VS extension): the string printers stop at *output-limit*, then the marker"""
    s = start()
    try:
        t0 = time.time()
        ev(s, "(count (pr-str (range)))", "\n65571\n", 30)   # in chars (UP1 A1): the marker is 35 chars, 37 bytes
        assert time.time() - t0 < 30
        ev(s, "(set! *output-limit* 40)", "\n40\n")
        ev(s, "(count (pr-str (range)))", "\n72\n")   # 40 bytes + the 32-char (34-byte) marker, counted in chars
    finally:
        s.close()


def test_binding_holds_for_its_form():
    """OUTPUT-CONTROL.md §7: `binding` governs what the form prints; the session's settings are as they were after"""
    s = start()
    try:
        ev(s, "(binding [*print-length* 2] (println (range)))", "(0 1 ...)")
        ev(s, "(binding [*print-length* 2] (range 4))", "(0 1 2 3)")
        ev(s, "(range 4)", "(0 1 2 3)")
        ev(s, "*print-length*", "\nnil\n")
    finally:
        s.close()


TESTS = [v for k, v in sorted(globals().items()) if k.startswith("test_")]


def eastern_now():
    """the time in US Eastern (the repository's rule for every reported time)"""
    try:
        import datetime
        import zoneinfo
        return datetime.datetime.now(zoneinfo.ZoneInfo("America/New_York")).strftime("%Y-%m-%d %H:%M ET")
    except Exception:
        return time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime())


def transcript(path):
    """records a real session on a pty (vs-repl over the engine): the screen after each step"""
    steps = [
        ("start", None, 1.5),
        ("a defn with a docstring", b'(defn sq "Square." [n] (* n n))\r', 0.8),
        ("call it", b"(map sq (range 5))\r", 0.8),
        ("*1 and *2 (a var is a value)", b"[*1 *2]\r", 0.8),
        ("doc", b"(doc sq)\r", 0.8),
        ("an exception is printed; the session keeps going", b'(throw (ex-info "boom" {:a 1}))\r', 0.8),
        ("a runaway loop, then C-c: the engine is killed and the session rebuilt from its journal",
         b"(loop [i 0] (recur (inc i)))\r", 1.0),
        ("(C-c)", b"\x03", 2.5),
        ("the session survived", b"(sq 7)\r", 0.8),
        ("a def, then Tab completes it from the session's vars", b"(def my-total 42)\r(inc my-to\t", 0.8),
        ("Enter", b")\r", 0.8),
        ("C-d", b"\x04", 1.0),
    ]
    s = pt.Session(argv(), 30, 90, env={"VS_REPL_HISTORY": os.path.join(TMP, "history-transcript")})
    out = ["# vs-repl transcript", "",
           "Recorded by `python3 vs/repl/test/pty_repl_test.py --transcript` (%s): vs/repl/vs-repl over the engine"
           % eastern_now(),
           "(vs/repl/repl.vs) on a real pty, 30 x 90, through the terminal layer's VT100 screen model. Each block is the",
           "screen after the step; the timings in it are this run's.", ""]
    try:
        for title, keys, settle in steps:
            if keys is not None:
                s.send(keys)
            s.pump(settle)
            rows = [s.screen.line(r) for r in range(s.screen.rows)]
            while rows and not rows[-1]:
                rows.pop()
            out += ["**%s**" % title, "", "```"] + rows + ["```", ""]
        st = s.wait_exit()
        out += ["exit code: %d" % st, ""]
    finally:
        s.close()
    with open(path, "w") as f:
        f.write("\n".join(out))
    print("wrote", path)


def main():
    global PROGRAM, TMP
    args = sys.argv[1:]
    verbose = "-v" in args
    pat = args[args.index("-k") + 1] if "-k" in args else None
    TMP = tempfile.mkdtemp(prefix="vs-repl-test-")
    PROGRAM = os.environ.get("PROGRAM")
    if not PROGRAM:
        PROGRAM = os.path.join(TMP, "repl.wasm")
        r = subprocess.run([os.path.join(VSROOT, "bin", "vs"), "compile", os.path.join(VSROOT, "src", "repl", "repl.vs"),
                            "-o", PROGRAM], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if r.returncode != 0:
            sys.stderr.write(r.stderr.decode(errors="replace"))
            print("PTY-REPL: the engine did not compile (rc %d)" % r.returncode)
            sys.exit(1)
    if "--transcript" in args:
        transcript(args[args.index("--transcript") + 1])
        return
    passed = failed = 0
    for t in TESTS:
        if pat and pat not in t.__name__:
            continue
        t0 = time.time()
        try:
            t()
            passed += 1
            if verbose:
                print("PASS  %-60s %.1fs" % (t.__name__, time.time() - t0))
        except Exception:
            failed += 1
            print("FAIL  %s\n%s" % (t.__name__, traceback.format_exc()))
    print("PTY-REPL: tests=%d pass=%d fail=%d" % (passed + failed, passed, failed))
    sys.exit(0 if failed == 0 and passed > 0 else 1)


if __name__ == "__main__":
    main()
