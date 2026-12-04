"""engine.py — what the REPL's two hosts share: finding and compiling the engine, starting it, reading its marks.

The engine is a guest program (vs/repl/repl.vs for the terminal, vs/repl/nrepl.vs for nREPL) that holds a session
in one wasmtime process (vs/repl/REPL-DECISIONS.md ruling 1). It talks to its host on its own stdout with APC marks
— ESC _ vsrepl:<what> ESC \\ — which the host strips:

    vsrepl:ready:<n>   the engine is up; <n> journaled inputs were replayed (a rebuild)
    vsrepl:busy        an evaluation started: C-c (or an nREPL interrupt) now kills the process
    vsrepl:idle        it finished; its input is in the journal

After every completed input it writes the journal (VS_REPL_JOURNAL); a rebuild starts a fresh process with
VS_REPL_REPLAY naming that file (ruling 2). Python 3 standard library only.
"""
import importlib.machinery
import importlib.util
import os
import shutil
import sys
import tempfile

sys.dont_write_bytecode = True   # the hosts load modules by path: leave no __pycache__ in the tree

HERE = os.path.dirname(os.path.realpath(__file__))
VS_TERM = os.path.normpath(os.path.join(HERE, "..", "term", "hosts", "wasmtime", "vs-term"))
VS_SRC = os.path.normpath(os.path.join(HERE, "..", "..", "src"))


def load_vs_term():
    """the terminal layer's wasmtime host as a module (raw mode, the pump, compile_vs) — one implementation"""
    loader = importlib.machinery.SourceFileLoader("vs_term", VS_TERM)
    spec = importlib.util.spec_from_loader("vs_term", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


vt = load_vs_term()
ARTIFACT_FLAGS = vt.ARTIFACT_FLAGS


def program(name, override=None):
    """the engine's linked .wasm: `override` (a .wasm or .vs path) else vs/repl/<name>.vs, compiled once (cached)"""
    src = override or os.path.join(HERE, name + ".vs")
    return vt.compile_vs(src) if src.endswith(".vs") else src


class Workdir:
    """the host's private directory: the journal lives here for the life of the host"""

    def __init__(self):
        self.path = tempfile.mkdtemp(prefix="vs-repl-")
        self.journal = os.path.join(self.path, "journal")

    def close(self):
        shutil.rmtree(self.path, ignore_errors=True)


def guest_env(journal=None, extra=()):
    """the engine's environment: where it is (PWD — the project root whose deps.edn it reads), its classpath, its
    history file, the journal, HOME (~/.gitlibs); the user's VS_REPL_* settings pass through"""
    # the classpath: the user's roots, then VS's own library sources (vs/src: `(require 'vs.term.lineedit)`); the
    # engine adds the project's deps.edn paths (ruling 7)
    user_path = os.environ.get("VS_REPL_PATH", "")
    env = {"PWD": os.getcwd(), "VS_REPL_PATH": ":".join(p for p in (user_path, VS_SRC) if p)}
    for k in ("VS_REPL_ROOT", "VS_REPL_HISTORY", "HOME"):
        if os.environ.get(k):
            env[k] = os.environ[k]
    if journal:
        env["VS_REPL_HOST"] = "1"
        env["VS_REPL_JOURNAL"] = journal
    for kv in extra:
        k, _, v = kv.partition("=")
        env[k] = v
    return env


def command(wasmtime, wasm, env, replay=None):
    """the wasmtime command line: the host's root preopened as / (the journal, the history file and the classpath
    are absolute host paths), the environment, the replay when rebuilding"""
    cmd = [wasmtime, "run"] + ARTIFACT_FLAGS + ["--dir", "/::/"]
    for k, v in env.items():
        cmd += ["--env", "%s=%s" % (k, v)]
    if replay:
        cmd += ["--env", "VS_REPL_REPLAY=%s" % replay]
    return cmd + [wasm]


class Marks:
    """splits the engine's stdout into data and marks; a mark may arrive split across reads"""

    OPEN = b"\x1b_vsrepl:"
    CLOSE = b"\x1b\\"

    def __init__(self):
        self.buf = b""

    def feed(self, data):
        """-> [("data", bytes) | ("mark", str)], in stream order"""
        self.buf += data
        out = []
        while self.buf:
            i = self.buf.find(b"\x1b_")
            if i < 0:
                # an ESC at the very end may begin a mark: hold it
                if self.buf.endswith(b"\x1b"):
                    if len(self.buf) > 1:
                        out.append(("data", self.buf[:-1]))
                    self.buf = b"\x1b"
                else:
                    out.append(("data", self.buf))
                    self.buf = b""
                break
            if i > 0:
                out.append(("data", self.buf[:i]))
                self.buf = self.buf[i:]
            if len(self.buf) < len(self.OPEN):
                if self.OPEN.startswith(self.buf):
                    break                    # wait for the rest
                out.append(("data", self.buf[:2]))
                self.buf = self.buf[2:]
                continue
            if not self.buf.startswith(self.OPEN):
                out.append(("data", self.buf[:2]))  # someone else's APC: not ours, pass it through
                self.buf = self.buf[2:]
                continue
            j = self.buf.find(self.CLOSE, len(self.OPEN))
            if j < 0:
                break                        # the mark is not complete yet
            out.append(("mark", self.buf[len(self.OPEN):j].decode("utf-8", "replace")))
            self.buf = self.buf[j + len(self.CLOSE):]
        return out


class Stderr:
    """the engine's stderr: lines pass through until wasmtime's report of a failed run starts, which is kept"""

    HEADER = b"Error: failed to run main module"

    def __init__(self):
        self.buf = b""
        self.report = None

    def feed(self, data):
        """-> the bytes to show now"""
        if self.report is not None:
            self.report += data
            return b""
        self.buf += data
        i = self.buf.find(self.HEADER)
        if i >= 0:
            out, self.report, self.buf = self.buf[:i], self.buf[i:], b""
            return out
        j = self.buf.rfind(b"\n")
        if j < 0:
            return b""
        out, self.buf = self.buf[:j + 1], self.buf[j + 1:]
        return out

    def trap(self):
        """the report's `wasm trap: …` line (or its last cause), or None"""
        if not self.report:
            return None
        lines = [ln.strip() for ln in self.report.decode("utf-8", "replace").splitlines()]
        for ln in lines:
            k = ln.find("wasm trap:")
            if k >= 0:
                return ln[k:]
        causes = [ln.split(":", 1)[1].strip() for ln in lines if ln[:1].isdigit() and ":" in ln]
        return causes[-1] if causes else lines[0]


# ── bencode, for framing only: the host finds message boundaries and reads interrupt requests ─────────────────

class Incomplete(Exception):
    pass


def bdecode(buf, i=0):
    """one value at i -> (value, end); byte strings stay bytes; Incomplete when buf ends first, ValueError if bad"""
    if i >= len(buf):
        raise Incomplete()
    c = buf[i:i + 1]
    if c == b"i":
        j = buf.find(b"e", i)
        if j < 0:
            raise Incomplete()
        return int(buf[i + 1:j]), j + 1
    if c in (b"l", b"d"):
        out, i = ([] if c == b"l" else {}), i + 1
        while True:
            if i >= len(buf):
                raise Incomplete()
            if buf[i:i + 1] == b"e":
                return out, i + 1
            v, i = bdecode(buf, i)
            if c == b"l":
                out.append(v)
            else:
                w, i = bdecode(buf, i)
                out[v] = w
    if c.isdigit():
        j = buf.find(b":", i)
        if j < 0:
            if not buf[i:].isdigit():
                raise ValueError("bad string length")
            raise Incomplete()
        n = int(buf[i:j])
        if j + 1 + n > len(buf):
            raise Incomplete()
        return buf[j + 1:j + 1 + n], j + 1 + n
    raise ValueError("unexpected byte %r at %d" % (c, i))


def bencode(v):
    if isinstance(v, bool):
        v = b"true" if v else b"false"
    if isinstance(v, int):
        return b"i%de" % v
    if isinstance(v, str):
        v = v.encode()
    if isinstance(v, bytes):
        return b"%d:%s" % (len(v), v)
    if isinstance(v, (list, tuple)):
        return b"l" + b"".join(bencode(x) for x in v) + b"e"
    if isinstance(v, dict):
        ks = sorted((k.encode() if isinstance(k, str) else k, x) for k, x in v.items() if x is not None)
        return b"d" + b"".join(bencode(k) + bencode(x) for k, x in ks) + b"e"
    raise TypeError("bencode: %r" % (v,))


def text(v):
    """a decoded byte string as text (None stays None)"""
    return v.decode("utf-8", "replace") if isinstance(v, bytes) else v
