#!/usr/bin/env python3
"""edit_pty_test.py — `vs edit` end to end on real pseudo-terminals: the verb (vs/bin/vs edit, through
vs/scripts/vs-wasm-leg and the wasmtime host vs/term/hosts/wasmtime/vs-term) runs the compiled editor on a pty this
test owns; keystrokes go in as bytes, the screen is read through vs/term/test/pty_test.py's VT100 model, and every
claim about saving is checked on the FILE ON DISK while the session is still running.

    python3 vs/veil/test/edit_pty_test.py [-v] [-k PATTERN] [--transcript FILE]

The editor is compiled once into a scratch cache (XDG_CACHE_HOME) before the first test. --transcript writes the
screens of one session (open, edit, undo, resize, quit) to FILE. Summary line: EDIT-PTY-TEST: tests=N pass=P fail=F;
exit 0 only when F = 0. Python 3 standard library only.
"""
import hashlib
import os
import re
import subprocess
import sys
import tempfile
import time
import traceback

HERE = os.path.dirname(os.path.realpath(__file__))
VSROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(VSROOT, "src", "term", "test"))
import pty_test  # noqa: E402  (Screen, Session: the terminal layer's own pty harness)

VS = os.path.join(VSROOT, "bin", "vs")
E = b"\x1b"
UP, DOWN, LEFT, RIGHT, END, PGDN = E + b"[A", E + b"[B", E + b"[D", E + b"[C", E + b"[F", E + b"[6~"
C_Q, C_S, C_Y, C_Z, BS = b"\x11", b"\x13", b"\x19", b"\x1a", b"\x7f"
SAMPLE = '(ns demo)\n(defn greet [n]\n  (str "hi " n))\n'
TMP = tempfile.mkdtemp(prefix="vs-edit-test-")
ENV = {"XDG_CACHE_HOME": os.path.join(TMP, "cache")}


def write(name, text):
    p = os.path.join(TMP, name)
    with open(p, "wb") as f:
        f.write(text.encode() if isinstance(text, str) else text)
    return p


def disk(p):
    with open(p, "rb") as f:
        return f.read().decode("utf-8", errors="replace")


def edit(path, rows=24, cols=80):
    """`vs edit path` on a fresh pty; waits for the editor's first frame (its status line)"""
    s = pty_test.Session([VS, "edit", path], rows, cols, ENV)
    s.expect(lambda sc: "Ln 1, Col 1" in sc.line(rows - 1), 30, "the status line")
    return s


def eventually(pred, what, timeout=8.0):
    end = time.time() + timeout
    while time.time() < end:
        if pred():
            return
        time.sleep(0.05)
    raise AssertionError("timed out waiting for " + what)


def on_disk(s, p, want, timeout=8.0):
    """the file holds want while the session runs (the screen keeps pumping meanwhile)"""
    end = time.time() + timeout
    while time.time() < end:
        s.pump(0.05)
        if disk(p) == want:
            return
    raise AssertionError("the file holds %r, not %r\n--- screen ---\n%s" % (disk(p), want, s.screen.text()))


# ── the tests ───────────────────────────────────────────────────────────────────────────────────────────────────

def test_open_shows_the_file_with_line_numbers():
    p = write("open.clj", SAMPLE)
    s = edit(p)
    try:
        sc = s.screen
        assert sc.line(0) == "  1 (ns demo)", sc.line(0)
        assert sc.line(1) == "  2 (defn greet [n]", sc.line(1)
        assert sc.line(2) == '  3   (str "hi " n))', sc.line(2)
        assert "open.clj" in sc.line(23) and "C-q quit" in sc.line(23), sc.line(23)
        assert (sc.r, sc.c) == (0, 4), (sc.r, sc.c)                  # the cursor after the gutter
    finally:
        s.close()


def test_typing_saves_every_edit_while_the_session_runs():
    p = write("typed.clj", SAMPLE)
    s = edit(p)
    try:
        s.send(b"XY")
        on_disk(s, p, "XY" + SAMPLE)
        s.send(DOWN + END + b"!")
        on_disk(s, p, 'XY(ns demo)\n(defn greet [n]!\n  (str "hi " n))\n')
        s.send(b"\rz" + BS + b"w")
        on_disk(s, p, 'XY(ns demo)\n(defn greet [n]!\nw\n  (str "hi " n))\n')
        s.expect(lambda sc: sc.line(2) == "  3 w" and "Ln 3, Col 2" in sc.line(23), what="line 3 is w")
        assert "saved" in s.screen.line(23), s.screen.line(23)
        s.send(C_Q)
        assert s.wait_exit() == 0
        assert b"typed.clj: 48 bytes, 7 saves" in s.raw, s.raw[-200:]
    finally:
        s.close()


def test_undo_and_redo_reach_the_disk():
    p = write("undo.txt", "abc\n")
    s = edit(p)
    try:
        s.send(END + b"d")
        on_disk(s, p, "abcd\n")
        s.send(BS + BS)
        on_disk(s, p, "ab\n")
        s.send(C_Z)
        on_disk(s, p, "abc\n")
        s.send(C_Z + C_Z)
        on_disk(s, p, "abc\n")                                      # both undone: d typed, then deleted
        s.send(C_Y)
        on_disk(s, p, "abcd\n")
        s.send(C_Q)
        assert s.wait_exit() == 0
    finally:
        s.close()


def test_a_new_file_is_created_at_the_first_edit():
    p = os.path.join(TMP, "new.md")
    s = edit(p)
    try:
        s.expect(lambda sc: "new file" in sc.line(23), what="new file")
        assert not os.path.exists(p)
        s.send(b"# hi\r")
        on_disk(s, p, "# hi\n")
        s.send(C_Q)
        assert s.wait_exit() == 0
    finally:
        s.close()


def test_utf8_wide_characters_and_tabs():
    p = write("u.txt", "\tx\n")
    s = edit(p)
    try:
        s.expect(lambda sc: sc.line(0) == "  1   x", what="the tab drawn to its stop (Veil's :tab-size, 2)")
        s.send("é😀".encode())
        on_disk(s, p, "é😀\tx\n")
        s.expect(lambda sc: (sc.r, sc.c) == (0, 7) and "Col 3" in sc.line(23), what="the cursor after é and 😀")
        s.send(BS)
        on_disk(s, p, "é\tx\n")
        s.send(C_Q)
        assert s.wait_exit() == 0
    finally:
        s.close()


def test_scrolling_and_paging():
    lines = "".join("line %d\n" % i for i in range(1, 101))
    p = write("long.txt", lines)
    s = edit(p, rows=12, cols=40)
    try:
        s.send(PGDN * 5)                                              # 12 rows: 11 of text, pages of 10 lines
        s.expect(lambda sc: "Ln 51, Col 1" in sc.line(11), what="line 51")
        assert any(s.screen.line(r).startswith(" 51 line 51") for r in range(11)), s.screen.text()
        s.send(b"*")
        on_disk(s, p, lines.replace("line 51\n", "*line 51\n"))
        s.send(C_Q)
        assert s.wait_exit() == 0
    finally:
        s.close()


def test_a_resize_redraws_at_the_new_size():
    p = write("resize.txt", "hello\n")
    s = edit(p)
    try:
        s.resize(10, 50)
        s.expect(lambda sc: "Ln 1, Col 1" in sc.line(9), what="the status line on row 10")
        s.send(b"!")
        on_disk(s, p, "!hello\n")
        s.expect(lambda sc: sc.line(0) == "  1 !hello", what="the edit at the new size")
        s.send(C_Q)
        assert s.wait_exit() == 0
    finally:
        s.close()


def test_c_c_does_not_quit_and_the_terminal_comes_back():
    p = write("cc.txt", "x\n")
    s = edit(p)
    try:
        s.send(b"\x03")
        s.expect(lambda sc: "C-q quits" in sc.line(23), what="the C-c hint")
        s.send(C_Q)
        assert s.wait_exit() == 0
        assert b"cc.txt: 2 bytes, 0 saves" in s.raw, s.raw[-120:]
        assert E + b"[?1049l" in s.raw, "the alternate screen is left"
    finally:
        s.close()


def test_piped_keys_edit_without_drawing():
    p = write("piped.txt", "a\n")
    r = subprocess.run([VS, "edit", p], input=END + b"bc" + C_Q, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                       env=dict(os.environ, **ENV), timeout=60)
    assert r.returncode == 0, r
    assert disk(p) == "abc\n", disk(p)
    assert E not in r.stdout, r.stdout                                # off a terminal: no escape byte
    assert r.stdout == b"piped.txt: 4 bytes, 2 saves\n", r.stdout


def test_usage_errors():
    for argv, want in [([], "no file"), ([TMP], "is a directory"), (["a", "b"], "takes one file"),
                       (["--bogus", "a"], "unknown option")]:
        r = subprocess.run([VS, "edit"] + argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        assert r.returncode == 2 and want in r.stderr.decode(), (argv, r.returncode, r.stderr)


TESTS = [v for k, v in sorted(globals().items()) if k.startswith("test_")]


def transcript(path):
    """the screens of one session, for the record"""
    p = write("demo.clj", SAMPLE)
    out = ["# `vs edit` on a pty — a transcript (vs/veil/test/edit_pty_test.py --transcript)", ""]

    def shot(title, s, rows):
        out.extend(["## " + title, "", "```"] + [s.screen.line(r) for r in range(rows)] + ["```", "",
                    "file on disk: `%r`" % disk(p), ""])
    s = edit(p)
    try:
        shot("open `demo.clj` (24 x 80)", s, 24)
        s.send(b"XY" + DOWN + END + b"!\rz" + BS + b"w")
        on_disk(s, p, 'XY(ns demo)\n(defn greet [n]!\nw\n  (str "hi " n))\n')
        s.expect(lambda sc: "Ln 3, Col 2" in sc.line(23), what="Ln 3")
        shot("after `X Y ↓ End ! Enter z Backspace w`", s, 24)
        s.send(C_Z)
        on_disk(s, p, 'XY(ns demo)\n(defn greet [n]!\n\n  (str "hi " n))\n')
        s.expect(lambda sc: sc.line(2) == "  3", what="w undone")
        shot("after C-z (undo)", s, 24)
        s.resize(12, 60)
        s.expect(lambda sc: "Ln" in sc.line(11), what="resized")
        shot("after a resize to 12 x 60", s, 12)
        s.send(C_Q)
        s.wait_exit()
        last = re.findall(rb"demo\.clj: \d+ bytes?, \d+ saves?", s.raw)[-1].decode()   # printed after the alternate screen
        out.extend(["## C-q", "", "exit %d; the line the editor prints on the main screen: `%s`" % (s.status, last), ""])
    finally:
        s.close()
    with open(path, "w") as f:
        f.write("\n".join(out))
    print("wrote", path)


def main():
    args = sys.argv[1:]
    verbose = "-v" in args
    pat = args[args.index("-k") + 1] if "-k" in args else None
    # compile the editor once into the scratch cache (a run with no terminal, quit at once)
    warm = write("warm.txt", "")
    r = subprocess.run([VS, "edit", warm], input=C_Q, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                       env=dict(os.environ, **ENV), timeout=300)
    if r.returncode != 0:
        sys.stderr.write(r.stdout.decode(errors="replace") + r.stderr.decode(errors="replace"))
        print("EDIT-PTY-TEST: the editor did not compile or run (rc %d)" % r.returncode)
        sys.exit(1)
    for name in sorted(os.listdir(os.path.join(ENV["XDG_CACHE_HOME"], "vs-edit"))):
        if name.endswith(".wasm"):
            with open(os.path.join(ENV["XDG_CACHE_HOME"], "vs-edit", name), "rb") as f:
                print("editor", name, "sha256", hashlib.sha256(f.read()).hexdigest())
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
    print("EDIT-PTY-TEST: tests=%d pass=%d fail=%d" % (passed + failed, passed, failed))
    sys.exit(0 if failed == 0 and passed > 0 else 1)


if __name__ == "__main__":
    main()
