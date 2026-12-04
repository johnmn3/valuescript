#!/usr/bin/env python3
"""pty_test.py — the terminal layer end to end on real pseudo-terminals.

    python3 vs/term/test/pty_test.py [-v] [-k PATTERN] [--transcript FILE]

Compiles vs/term/demo/repl.vs once (vs/bin/vs compile; or PROGRAM=<repl.wasm>), then drives it through the wasmtime
host (vs/term/hosts/wasmtime/vs-term) on a pty the test owns: keystrokes in as bytes, the terminal's output through a
small VT100 screen model, assertions on what the screen SHOWS (the input row, the cursor) — not on byte patterns. The
plain-mode tests run the same program over pipes and assert that no escape byte is written.

Summary line: PTY-TEST: tests=N pass=P fail=F; exit 0 only when F = 0. Python 3 standard library only.
"""
import fcntl
import os
import shlex
import pty
import select
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
import traceback
import unicodedata

HERE = os.path.dirname(os.path.realpath(__file__))
VSROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
WRAPPER = os.path.join(VSROOT, "src", "term", "hosts", "wasmtime", "vs-term")
ARTIFACT_FLAGS = ["-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W", "max-wasm-stack=67108864"]
E = b"\x1b"
UP, DOWN, LEFT, RIGHT = E + b"[A", E + b"[B", E + b"[D", E + b"[C"
HOME, END, DEL = E + b"[H", E + b"[F", E + b"[3~"
PROMPT = "vs=> "


# ── a VT100 screen model: enough of xterm for the editor's output (CR LF BS, CSI A B C D H J K m, deferred wrap) ──

def cell_width(ch):
    if unicodedata.combining(ch):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1


class Screen:
    def __init__(self, rows, cols):
        self.rows, self.cols = rows, cols
        self.grid = [[" "] * cols for _ in range(rows)]
        self.r = self.c = 0
        self.wrap = False
        self.buf = b""

    def resize(self, rows, cols):
        g = [[" "] * cols for _ in range(rows)]
        for i in range(min(rows, self.rows)):
            for j in range(min(cols, self.cols)):
                g[i][j] = self.grid[i][j]
        self.grid, self.rows, self.cols = g, rows, cols
        self.r, self.c, self.wrap = min(self.r, rows - 1), min(self.c, cols - 1), False

    def linefeed(self):
        if self.r == self.rows - 1:
            self.grid.pop(0)
            self.grid.append([" "] * self.cols)
        else:
            self.r += 1

    def put(self, ch):
        w = cell_width(ch)
        if w == 0:
            return
        if self.wrap:
            self.linefeed()
            self.c, self.wrap = 0, False
        if self.c + w > self.cols:
            self.linefeed()
            self.c = 0
        self.grid[self.r][self.c] = ch
        if w == 2:
            self.grid[self.r][self.c + 1] = ""
        self.c += w
        if self.c >= self.cols:
            self.c, self.wrap = self.cols - 1, True

    def csi(self, params, final):
        ps = [int(p) if p.isdigit() else 0 for p in params.lstrip("?").split(";")] if params else []
        n = ps[0] if ps and ps[0] > 0 else 1
        self.wrap = False if final in "ABCDHJKf" else self.wrap
        if final == "A":
            self.r = max(0, self.r - n)
        elif final == "B":
            self.r = min(self.rows - 1, self.r + n)
        elif final == "C":
            self.c = min(self.cols - 1, self.c + n)
        elif final == "D":
            self.c = max(0, self.c - n)
        elif final in "Hf":
            self.r = min(self.rows - 1, (ps[0] if ps and ps[0] else 1) - 1)
            self.c = min(self.cols - 1, (ps[1] if len(ps) > 1 and ps[1] else 1) - 1)
        elif final == "J":
            mode = ps[0] if ps else 0
            if mode == 2:
                self.grid = [[" "] * self.cols for _ in range(self.rows)]
            elif mode == 0:
                self.grid[self.r][self.c:] = [" "] * (self.cols - self.c)
                for i in range(self.r + 1, self.rows):
                    self.grid[i] = [" "] * self.cols
        elif final == "K":
            self.grid[self.r][self.c:] = [" "] * (self.cols - self.c)

    def feed(self, data):
        s = self.buf + data
        i, n = 0, len(s)
        while i < n:
            b = s[i]
            if b == 0x1B:
                if i + 1 >= n:
                    break
                if s[i + 1] == ord("["):
                    j = i + 2
                    while j < n and 0x20 <= s[j] <= 0x3F:
                        j += 1
                    if j >= n:
                        break
                    self.csi(s[i + 2:j].decode("latin-1"), chr(s[j]))
                    i = j + 1
                else:
                    i += 2
                continue
            if b == 0x0D:
                self.c, self.wrap = 0, False
            elif b == 0x0A:
                self.linefeed()
                self.wrap = False
            elif b == 0x08:
                self.c, self.wrap = max(0, self.c - 1), False
            elif b < 0x20 or b == 0x7F:
                pass
            else:
                L = 1 if b < 0x80 else 2 if b < 0xE0 else 3 if b < 0xF0 else 4
                if i + L > n:
                    break
                self.put(s[i:i + L].decode("utf-8", errors="replace"))
                i += L
                continue
            i += 1
        self.buf = s[i:]

    def line(self, r):
        return "".join(self.grid[r]).rstrip()

    def text(self):
        return "\n".join(self.line(r) for r in range(self.rows))

    def prompt_row(self):
        for r in range(self.rows - 1, -1, -1):
            if self.line(r).startswith(PROMPT.rstrip()):
                return r
        return None

    def input_line(self):
        """the text after the prompt on the last prompt row"""
        r = self.prompt_row()
        return None if r is None else self.line(r)[len(PROMPT):]


# ── a session on a pty ──────────────────────────────────────────────────────────────────────────────────────────

class Session:
    def __init__(self, argv, rows=24, cols=80, env=None):
        self.screen = Screen(rows, cols)
        self.raw = b""
        pid, fd = pty.fork()
        if pid == 0:
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
            os.execvpe(argv[0], argv, dict(os.environ, **(env or {})))
        self.pid, self.fd, self.status = pid, fd, None

    def pump(self, t=0.05):
        end = time.time() + t
        while True:
            r, _, _ = select.select([self.fd], [], [], max(0, end - time.time()))
            if not r:
                return
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                return
            if not data:
                return
            self.raw += data
            self.screen.feed(data)

    def send(self, data, settle=0.0):
        os.write(self.fd, data)
        if settle:
            self.pump(settle)

    def expect(self, pred, timeout=8.0, what=None):
        end = time.time() + timeout
        while time.time() < end:
            self.pump(0.05)
            if pred(self.screen):
                return
        raise AssertionError("timed out waiting for %s\n--- screen ---\n%s\n--- cursor %s ---"
                             % (what or pred, self.screen.text(), (self.screen.r, self.screen.c)))

    def expect_text(self, s, timeout=8.0):
        self.expect(lambda sc: s in sc.text(), timeout, repr(s))

    def expect_input(self, s, timeout=8.0):
        self.expect(lambda sc: sc.input_line() == s, timeout, "input line %r" % s)

    def prompt(self, timeout=8.0):
        """waits for an empty input line at the bottom-most prompt"""
        self.expect(lambda sc: sc.input_line() == "" and sc.r == sc.prompt_row() and sc.c == len(PROMPT),
                    timeout, "a fresh prompt")

    def resize(self, rows, cols):
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        self.screen.resize(rows, cols)

    def wait_exit(self, timeout=8.0):
        end = time.time() + timeout
        while time.time() < end:
            self.pump(0.05)
            pid, st = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                self.pump(0.1)
                self.status = os.waitstatus_to_exitcode(st)
                return self.status
        raise AssertionError("the session did not exit\n" + self.screen.text())

    def close(self):
        if self.status is None:
            try:
                os.kill(self.pid, signal.SIGKILL)
                os.waitpid(self.pid, 0)
            except OSError:
                pass
        try:
            os.close(self.fd)
        except OSError:
            pass


PROGRAM = None
# the host under test: the wasmtime CLI host by default; HOST="<command>" runs the same suite against another host
# that keeps the same contract (the command gets the program's .wasm as its last argument)
HOST = shlex.split(os.environ["HOST"]) if os.environ.get("HOST") else [WRAPPER]


def host(*extra):
    return HOST + [PROGRAM] + list(extra)


def start(rows=24, cols=80):
    s = Session(host(), rows, cols)
    s.prompt()
    return s


# ── the tests ───────────────────────────────────────────────────────────────────────────────────────────────────

def test_startup_banner_and_prompt():
    s = start()
    try:
        s.expect_text("VS terminal layer demo")
        assert s.screen.input_line() == ""
    finally:
        s.close()


def test_type_and_accept():
    s = start()
    try:
        s.send(b"(+ 1 2)")
        s.expect_input("(+ 1 2)")
        s.send(b"\r")
        s.expect_text('echo: "(+ 1 2)"')
        s.prompt()
    finally:
        s.close()


def test_arrows_home_end_delete():
    s = start()
    try:
        s.send(b"abc" + LEFT + LEFT + b"X")
        s.expect_input("aXbc")
        s.expect(lambda sc: sc.c == len(PROMPT) + 2, what="cursor after X")
        s.send(HOME + b"<" + END + b">")
        s.expect_input("<aXbc>")
        s.send(HOME + RIGHT + DEL)
        s.expect_input("<Xbc>")
        s.send(b"\x01" + b"^" + b"\x05" + b"$")              # C-a C-e
        s.expect_input("^<Xbc>$")
        s.send(b"\x7f\x7f")
        s.expect_input("^<Xbc")
        s.send(b"\r")
        s.expect_text('echo: "^<Xbc"')
    finally:
        s.close()


def test_word_motion_and_kills():
    s = start()
    try:
        s.send(b"(map inc coll)")
        s.send(E + b"b" + E + b"b")                          # M-b M-b: before "inc"
        s.send(b"X")
        s.expect_input("(map Xinc coll)")
        s.send(E + b"[1;5C")                                 # C-Right: after "Xinc"
        s.send(b"!")
        s.expect_input("(map Xinc! coll)")
        s.send(b"\x17")                                      # C-w: kill "(map Xinc!" back to the space
        s.expect_input("(map  coll)")
        s.send(b"\x19")                                      # C-y: yank it back
        s.expect_input("(map Xinc! coll)")
        s.send(b"\x05" + E + b"\x7f")                        # C-e, M-Backspace: kill "coll)" (the word and its tail)
        s.expect_input("(map Xinc!")                         # (the screen row's trailing space is not visible)
        s.expect(lambda sc: sc.c == len(PROMPT) + len("(map Xinc! "), what="the cursor after the kept space")
        s.send(b"\x01\x0b")                                  # C-a C-k
        s.expect_input("")
    finally:
        s.close()


def test_history_recall():
    s = start()
    try:
        for line in (b"first", b"second", b"third"):
            s.send(line + b"\r")
            s.expect_text('echo: "%s"' % line.decode())
            s.prompt()
        s.send(b"draft")
        s.send(UP)
        s.expect_input("third")
        s.send(UP + UP)
        s.expect_input("first")
        s.send(UP)
        s.expect_input("first")                              # the oldest stays
        s.send(DOWN)
        s.expect_input("second")
        s.send(DOWN + DOWN)
        s.expect_input("draft")                              # past the newest: the draft is back
        s.send(b"\x15" + b"\x10")                            # C-u, C-p
        s.expect_input("third")
        s.send(b" again\r")
        s.expect_text('echo: "third again"')
        s.prompt()
        s.send(b":history\r")
        s.expect_text('4  "third again"')
    finally:
        s.close()


def test_completion():
    s = start()
    try:
        s.send(b"(pri\t")
        s.expect_input("(println")
        s.send(b"\x15(redu\t")                               # reduce / reductions: their common prefix
        s.expect_input("(reduc")
        s.send(b"\t\t")                                      # Tab cannot extend: Tab Tab lists them
        s.expect(lambda sc: any("reduce " in sc.line(r) and "reductions" in sc.line(r) for r in range(sc.rows)),
                 what="the candidate list")
        s.expect_input("(reduc")                             # a fresh prompt below the list keeps the input
        s.send(b"e x)\r")
        s.expect_text('echo: "(reduce x)"')
    finally:
        s.close()


def test_ctrl_c_cancels_the_line_and_the_session_survives():
    s = start()
    try:
        s.send(b"half a thought")
        s.expect_input("half a thought")
        s.send(b"\x03")
        s.expect_text("half a thought^C")
        s.prompt()
        s.send(b"after\r")
        s.expect_text('echo: "after"')
        s.prompt()
        s.send(UP)
        s.expect_input("after")                              # the cancelled line never reached the history
        s.send(UP)
        s.expect_input("after")
    finally:
        s.close()


def test_a_typed_keyword_is_just_a_line():
    s = start()
    try:
        s.send(b":eof\r")                                    # a `:`-led string is a keyword in VS: still a line
        s.expect_text('echo: ":eof"')
        s.prompt()
        s.send(b":interrupt\r")
        s.expect_text('echo: ":interrupt"')
        s.prompt()
    finally:
        s.close()


def test_sigint_to_the_host_is_an_interrupt():
    s = start()
    try:
        s.send(b"pending")
        s.expect_input("pending")
        os.kill(s.pid, signal.SIGINT)
        s.expect_text("pending^C")
        s.prompt()
    finally:
        s.close()


def test_multi_line_input():
    s = start()
    try:
        s.send(b"(defn sq [x]\r")
        s.expect(lambda sc: any(sc.line(r) == "  .." for r in range(sc.rows)), what="the continuation prompt")
        s.send(b"  (* x x))\r")
        s.expect_text('echo: "(defn sq [x]\\n  (* x x))"')
        s.prompt()
        s.send(b"(a" + E + b"\r" + b"b)")                    # M-Enter inserts a newline anywhere
        s.send(UP + b"Z")                                    # Up moves within the input first
        s.send(b"\r")
        s.expect_text('echo: "(aZ\\nb)"')
    finally:
        s.close()


def test_bracketed_paste_does_not_accept():
    s = start()
    try:
        s.send(E + b"[200~(+ 1\r2)" + E + b"[201~")
        s.expect(lambda sc: "  .. 2)" in sc.text(), what="the pasted second line")
        assert 'echo:' not in s.screen.text().split(PROMPT)[-1]
        s.send(b"\r")
        s.expect_text('echo: "(+ 1\\n2)"')
    finally:
        s.close()


def test_typeahead_is_not_lost():
    s = start()
    try:
        s.send(b"one\rtwo\rthree\r")
        s.expect_text('echo: "three"')
        t = s.screen.text()
        assert t.index('echo: "one"') < t.index('echo: "two"') < t.index('echo: "three"')
    finally:
        s.close()


def test_resize_is_delivered_in_band():
    s = start(24, 80)
    try:
        s.send(b":size\r")
        s.expect_text("24 rows x 80 columns")
        s.prompt()
        s.send(b"keep")
        s.expect_input("keep")
        s.resize(30, 100)
        time.sleep(0.3)
        s.send(b"\x15:size\r")
        s.expect_text("30 rows x 100 columns")
        s.prompt()
    finally:
        s.close()


def test_a_resize_waits_for_a_paste_to_end():
    """the key-boundary rule: an event is never inserted inside a bracketed paste, however slow the paste"""
    s = start()
    try:
        s.send(E + b"[200~abc")
        s.pump(0.3)
        s.resize(30, 100)
        time.sleep(0.4)
        s.send(b"def" + E + b"[201~")
        s.expect_input("abcdef")
        s.send(b"\x15:size\r")
        s.expect_text("30 rows x 100 columns")
    finally:
        s.close()


def test_wrapping_and_the_cursor():
    s = start(24, 20)
    try:
        s.send(b"0123456789abcdefghijklmnopqrstuvwxyz")      # 5 + 36 cells: rows of 20, 20, 1
        s.expect(lambda sc: sc.line(sc.r) == "z", what="the third row")
        r = s.screen.prompt_row()
        assert s.screen.line(r) == "vs=> 0123456789abcde", s.screen.line(r)
        assert s.screen.line(r + 1) == "fghijklmnopqrstuvwxy"
        assert (s.screen.r, s.screen.c) == (r + 2, 1)
        s.send(b"\x01X")
        s.expect(lambda sc: sc.line(sc.prompt_row()) == "vs=> X0123456789abcd", what="the insert at the start")
        assert s.screen.line(r + 1) == "efghijklmnopqrstuvwx" and s.screen.line(r + 2) == "yz"
        assert (s.screen.r, s.screen.c) == (r, 6)
        s.send(b"\x15")                                      # C-u: everything before the cursor (the X)
        s.send(b"\x0b")                                      # C-k: the rest
        s.expect(lambda sc: sc.input_line() == "" and sc.line(r + 1) == "", what="the rows cleared")
        s.send(b"abcdefghijklmno")                           # exactly 20 cells: the cursor at the next row's start
        s.expect(lambda sc: sc.line(r) == "vs=> abcdefghijklmno" and (sc.r, sc.c) == (r + 1, 0),
                 what="the exact fill")
    finally:
        s.close()


def test_wide_and_multibyte_characters():
    s = start()
    try:
        s.send("é中文".encode())
        s.expect_input("é中文")
        assert s.screen.c == len(PROMPT) + 5
        s.send(LEFT + b"x")
        s.expect_input("é中x文")
        assert s.screen.c == len(PROMPT) + 4
        s.send(b"\r")
        s.expect_text("echo:")
    finally:
        s.close()


def test_clear_screen():
    s = start()
    try:
        s.send(b"one\r")
        s.expect_text('echo: "one"')
        s.send(b"kept\x0c")
        s.expect(lambda sc: sc.line(0) == "vs=> kept" and 'echo' not in sc.text(), what="a cleared screen")
    finally:
        s.close()


def test_ctrl_d_ends_the_session_and_restores_the_terminal():
    probe = ("import subprocess,sys,termios;rc=subprocess.call(sys.argv[1:]);a=termios.tcgetattr(0);"
             "print('RESTORED', bool(a[3]&termios.ECHO), bool(a[3]&termios.ICANON), bool(a[3]&termios.ISIG), rc)")
    s = Session([sys.executable, "-c", probe] + host())
    try:
        s.prompt()
        s.send(b"\x04")
        s.expect_text("bye")
        s.expect_text("RESTORED True True True 0")
        assert s.wait_exit() == 0
    finally:
        s.close()


def test_sigterm_restores_the_terminal():
    probe = ("import subprocess,sys,termios;p=subprocess.Popen(sys.argv[1:]);print('PID',p.pid,flush=True);"
             "rc=p.wait();a=termios.tcgetattr(0);print('RESTORED', bool(a[3]&termios.ECHO), bool(a[3]&termios.ICANON), rc)")
    s = Session([sys.executable, "-c", probe] + host())
    try:
        s.prompt()
        pid = int([ln for ln in s.screen.text().splitlines() if ln.startswith("PID ")][0].split()[1])
        os.kill(pid, signal.SIGTERM)
        s.expect_text("RESTORED True True 143")
    finally:
        s.close()


def test_raw_mode_is_the_hosts_and_announced():
    probe = ("import subprocess,sys,termios,time;p=subprocess.Popen(sys.argv[1:]);time.sleep(1.5);"
             "a=termios.tcgetattr(0);print('RAW', bool(a[3]&termios.ECHO), bool(a[3]&termios.ICANON), "
             "bool(a[3]&termios.ISIG), bool(a[1]&termios.ONLCR), flush=True);p.wait()")
    s = Session([sys.executable, "-c", probe] + host())
    try:
        s.expect_text("RAW False False False True")          # no echo, no line discipline, no signal keys; ONLCR kept
        s.send(b"\x04")
        s.wait_exit()
    finally:
        s.close()


def run_plain(stdin_bytes, argv=None):
    r = subprocess.run(argv or host(), input=stdin_bytes, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, timeout=30)
    return r.returncode, r.stdout, r.stderr


def test_piped_stdin_plain_lines_no_escapes():
    rc, out, err = run_plain(b"(+ 1\n  2)\n:size\nlast line, no newline")
    assert rc == 0, (rc, err)
    assert b"\x1b" not in out, out
    assert out.decode().splitlines() == ['echo: "(+ 1\\n  2)"', "no terminal: plain mode",
                                         'echo: "last line, no newline"'], out


def test_script_redirect_plain():
    with tempfile.NamedTemporaryFile("wb", suffix=".vs", delete=False) as f:
        f.write(b"(def x\n  42)\n\n(str x)\n")
        path = f.name
    try:
        with open(path, "rb") as fin:
            r = subprocess.run(host(), stdin=fin, stdout=subprocess.PIPE, timeout=30)
        assert r.returncode == 0 and b"\x1b" not in r.stdout
        assert r.stdout.decode().splitlines() == ['echo: "(def x\\n  42)"', 'echo: "(str x)"'], r.stdout
    finally:
        os.unlink(path)


def test_piped_stdin_with_a_terminal_stdout():
    """stdin a pipe, stdout a terminal: the host stays out of the way, the guest writes no escape"""
    probe = ("import subprocess,sys;r=subprocess.run(sys.argv[1:],input=b'hello\\n:quit\\n');print('RC',r.returncode)")
    s = Session([sys.executable, "-c", probe] + host())
    try:
        s.expect_text("RC 0")
        assert 'echo: "hello"' in s.screen.text()
        assert b"\x1b" not in s.raw, s.raw
    finally:
        s.close()


def test_terminal_stdin_with_a_piped_stdout():
    """`vs-term repl.wasm | cat`: no raw mode, no prompt, no escape in the pipe"""
    master, slave = os.openpty()
    p = subprocess.Popen(host(), stdin=slave, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    os.close(slave)
    try:
        os.write(master, b"(a\nb)\n")
        time.sleep(0.5)
        os.write(master, b"\x04")                              # cooked mode: ^D at a line start is end of input
        out, _ = p.communicate(timeout=30)
        assert p.returncode == 0
        assert b"\x1b" not in out and b"vs=>" not in out, out
        assert out.decode().splitlines() == ['echo: "(a\\nb)"'], out
    finally:
        os.close(master)


def test_bare_wasmtime_on_a_cooked_terminal():
    """no host shim: wasmtime run on a terminal the kernel keeps cooked — a prompt, plain lines, no escape"""
    s = Session(["wasmtime", "run"] + ARTIFACT_FLAGS + [PROGRAM])
    try:
        s.expect_text("vs=>")
        s.send(b"abc\x7f\x7fX\r")                             # the kernel's line discipline edits; the guest does not
        s.expect_text('echo: "aX"')
        s.send(b"\x04")
        assert s.wait_exit() == 0
        assert b"\x1b" not in s.raw, s.raw
    finally:
        s.close()


# ── the wasmtime host's trap report (vs-term only: it is that host's, not the contract's) ──────────────────────────

TRAP_PROBE = b"""(ns trap-probe
  "reaches `unreachable` on purpose, three calls deep: vs.core/rt-trap, the runtime's loud wall")
(defn deep [n] (if (= n 0) (vs.core/rt-trap) (+ 1 (deep (dec n)))))
(when (= "1" (System/getenv "TRAP_ALT")) (print (bytes (byte 27) "[?1049h")))
(println "about to trap")
(deep 2)
"""
TRAP = {}


def trap_program():
    """the probe compiled once (vs/bin/vs compile), its names beside it -> its .wasm"""
    if "wasm" not in TRAP:
        d = tempfile.mkdtemp(prefix="vs-term-trap-")
        src, wasm = os.path.join(d, "trap_probe.vs"), os.path.join(d, "trap_probe.wasm")
        with open(src, "wb") as f:
            f.write(TRAP_PROBE)
        r = subprocess.run([os.path.join(VSROOT, "bin", "vs"), "compile", src, "-o", wasm],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=300)
        assert r.returncode == 0 and os.path.exists(wasm[:-5] + ".names"), r.stderr
        TRAP["wasm"] = wasm
    return TRAP["wasm"]


def test_wasmtime_host_names_a_trap_off_a_terminal():
    """off a terminal stdin and stdout are the guest's; wasmtime's error at a trap becomes the report: the reason, the
    backtrace through the program's names, no Rust frames — and the child's exit code"""
    r = subprocess.run([WRAPPER, trap_program()], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, timeout=60)
    err = r.stderr.decode(errors="replace")
    assert r.returncode == 134, (r.returncode, err)
    assert r.stdout == b"about to trap\n", r.stdout
    assert err.startswith("vs-term: the program trapped: wasm `unreachable` instruction executed\n"), err
    frames = err.split("innermost first", 1)[1]
    assert frames.count("trap-probe/deep") == 3, err                      # deep 2 -> deep 1 -> deep 0 -> the trap
    assert "Error: failed to run main module" not in err and "Stack backtrace" not in err, err


def test_wasmtime_host_relays_a_trap_as_is_without_names():
    """no names file beside the program: wasmtime's own text, unchanged"""
    bare = os.path.join(tempfile.mkdtemp(prefix="vs-term-bare-"), "bare.wasm")
    with open(trap_program(), "rb") as f, open(bare, "wb") as g:
        g.write(f.read())
    r = subprocess.run([WRAPPER, bare], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, timeout=60)
    err = r.stderr.decode(errors="replace")
    assert r.returncode == 134, (r.returncode, err)
    assert err.startswith("Error: failed to run main module") and "<wasm function" in err, err
    assert "vs-term: the program trapped" not in err, err


def test_wasmtime_host_names_a_trap_on_a_terminal_and_restores_it():
    """on a terminal the trapped guest cannot leave its screen: the host gives the main screen back, restores the
    terminal's mode, then reports"""
    probe = ("import subprocess,sys,termios;rc=subprocess.call(sys.argv[1:]);a=termios.tcgetattr(0);"
             "print('RESTORED', bool(a[3]&termios.ECHO), bool(a[3]&termios.ICANON), rc)")
    s = Session([sys.executable, "-c", probe, WRAPPER, "--env", "TRAP_ALT=1", trap_program()])
    try:
        s.expect_text("RESTORED True True 134", timeout=60)
        alt_on, alt_off = s.raw.find(b"\x1b[?1049h"), s.raw.rfind(b"\x1b[?1049l")
        report = s.raw.find(b"vs-term: the program trapped")
        assert 0 <= alt_on < alt_off < report, s.raw
        assert b"trap-probe/deep" in s.raw[report:], s.raw
    finally:
        s.close()


TESTS = [v for k, v in sorted(globals().items()) if k.startswith("test_")]


# ── the demo transcript ─────────────────────────────────────────────────────────────────────────────────────────

def transcript(path):
    steps = [
        ("start", None),
        ("type `(map inc [1 2 3])`", b"(map inc [1 2 3])"),
        ("C-a, M-f M-f (two words right), M-Backspace (kill `inc`), type `#(* % 10)`",
         b"\x01" + E + b"f" + E + b"f" + E + b"\x7f" + b"#(* % 10)"),
        ("C-e, Enter — accepted (the demo echoes the input)", b"\x05\r"),
        ("type `(defn sq [x]` then Enter — the form is open, so Enter inserts a newline", b"(defn sq [x]\r"),
        ("type `  (* x x))` then Enter — complete, accepted", b"  (* x x))\r"),
        ("type `(redu` then Tab — completion extends to the common prefix", b"(redu\t"),
        ("Tab Tab — the candidates are listed", b"\t\t"),
        ("type `e + [1 2])` — then C-c: the line is cancelled, the session continues", b"e + [1 2])\x03"),
        ("Up — history recall (the cancelled line is not in it)", UP),
        ("Up — inside a multi-line input, Up moves between its lines first", UP),
        ("C-p — always the history: the older entry", b"\x10"),
        ("C-e, C-u (kill the line), type `:size`, Enter", b"\x05\x15:size\r"),
        ("the terminal is resized to 30 x 100 (SIGWINCH -> ESC [ 8 ; 30 ; 100 t in-band), `:size`", "RESIZE"),
        ("C-d on the empty line — end of input", b"\x04"),
    ]
    s = Session(host(), 18, 72)
    out = ["# vs-term demo transcript", "",
           "Recorded by `python3 vs/term/test/pty_test.py --transcript` (%s): the demo (vs/term/demo/repl.vs) under the"
           % time.strftime("%Y-%m-%d"),
           "wasmtime host (vs/term/hosts/wasmtime/vs-term) on a real pty, 18 x 72. Each block is the screen the VT100",
           "model shows after the keys; `█` marks the cursor.", ""]
    try:
        for title, keys in steps:
            if keys == "RESIZE":
                s.resize(30, 100)
                time.sleep(0.3)
                s.send(b":size\r")
            elif keys is not None:
                s.send(keys)
            s.pump(1.2 if keys is not None else 2.0)
            sc = s.screen
            rows = []
            for r in range(sc.rows):
                ln = "".join(sc.grid[r])
                if r == sc.r:
                    ln = ln[:sc.c] + "█" + ln[sc.c + 1:]
                rows.append(ln.rstrip())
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
    global PROGRAM
    args = sys.argv[1:]
    verbose = "-v" in args
    pat = args[args.index("-k") + 1] if "-k" in args else None
    tdir = tempfile.mkdtemp(prefix="vs-term-test-")
    PROGRAM = os.environ.get("PROGRAM")
    if not PROGRAM:
        PROGRAM = os.path.join(tdir, "repl.wasm")
        r = subprocess.run([os.path.join(VSROOT, "bin", "vs"), "compile", os.path.join(VSROOT, "src", "term", "demo", "repl.vs"),
                            "-o", PROGRAM], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if r.returncode != 0:
            sys.stderr.write(r.stderr.decode(errors="replace"))
            print("PTY-TEST: the demo did not compile (rc %d)" % r.returncode)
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
    print("PTY-TEST: tests=%d pass=%d fail=%d" % (passed + failed, passed, failed))
    sys.exit(0 if failed == 0 and passed > 0 else 1)


if __name__ == "__main__":
    main()
