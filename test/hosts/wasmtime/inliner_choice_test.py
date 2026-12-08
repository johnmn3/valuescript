#!/usr/bin/env python3
"""THE INLINER's choice in vs-term (scripts/vs-wasm-leg --help, THE INLINER; src/term/hosts/wasmtime/NOTES.md):
a bare `--bridge` run is one-shot and takes no `-C inlining=y` (the `run` row); `--serve` is long-lived and takes it
(the `serve` row) up to a module of SERVE_INLINE_MAX bytes, past which it runs without and says so on stderr;
VS_INLINING forces either way. Checked twice: vs-term's own choice function, and the words that reach wasmtime —
a stand-in `wasmtime` that writes its argv, so no module is compiled. The modules are sparse files: no disk, no
compile."""
import contextlib
import importlib.machinery
import importlib.util
import io
import os
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("wasmtime")
ON = ["-C", "inlining=y"]


def load_vs_term():
    loader = importlib.machinery.SourceFileLoader("vs_term", hostlib.VS_TERM)
    spec = importlib.util.spec_from_loader("vs_term", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def choose(vt, bridge, serve, program, inlining=None):
    """vt.inliner_words under VS_INLINING=<inlining> (None: unset), with what it wrote on stderr"""
    saved = os.environ.pop("VS_INLINING", None)
    if inlining is not None:
        os.environ["VS_INLINING"] = inlining
    err = io.StringIO()
    try:
        with contextlib.redirect_stderr(err):
            words = vt.inliner_words(bridge, serve, program)
    finally:
        os.environ.pop("VS_INLINING", None)
        if saved is not None:
            os.environ["VS_INLINING"] = saved
    return words, err.getvalue()


def run_words(fake, flag, program, tmp):
    """the inliner words vs-term hands wasmtime for `vs-term <flag> <program>` (VS_INLINING unset), and its stderr"""
    argv_file = os.path.join(tmp, "argv")
    if os.path.exists(argv_file):
        os.remove(argv_file)
    env = dict(os.environ)
    env.pop("VS_INLINING", None)
    env["ARGV_FILE"] = argv_file
    r = subprocess.run([sys.executable, hostlib.VS_TERM, "--wasmtime", fake, flag, program], env=env,
                       stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
    argv = open(argv_file).read().split("\n") if os.path.exists(argv_file) else None
    words = None if argv is None else [a for a in argv if a in ("-C", "inlining=y")]
    return words, r.returncode, r.stderr.decode(errors="replace")


def main():
    vt = load_vs_term()
    bound = vt.SERVE_INLINE_MAX
    C.check("SERVE_INLINE_MAX is 6,000,000 B (above 3659ca036's largest measured module, 5.71 MB)", bound == 6000000,
            bound)
    tmp = tempfile.mkdtemp(prefix="inliner-choice-")
    try:
        small, at, big = (os.path.join(tmp, n) for n in ("small.wasm", "at.wasm", "big.wasm"))
        for path, size in ((small, 800000), (at, bound), (big, bound + 1)):
            with open(path, "wb") as f:
                f.truncate(size)

        w, e = choose(vt, True, False, small)
        C.check("bare --bridge: no inliner (the `run` row)", w == [], (w, e))
        w, e = choose(vt, True, False, big)
        C.check("bare --bridge past the bound: no inliner, no line", w == [] and e == "", (w, e))
        w, e = choose(vt, True, True, small)
        C.check("--serve, 0.8 MB: the inliner (the `serve` row)", w == ON and e == "", (w, e))
        w, e = choose(vt, True, True, at)
        C.check("--serve at exactly the bound: the inliner", w == ON and e == "", (w, e))
        w, e = choose(vt, True, True, big)
        C.check("--serve one byte past the bound: no inliner, one stderr line naming the bound",
                w == [] and e.count("\n") == 1 and str(bound) in e and "VS_INLINING=1" in e, (w, e))
        w, e = choose(vt, False, False, small)
        C.check("terminal mode: no inliner", w == [], (w, e))
        w, e = choose(vt, True, False, small, "1")
        C.check("VS_INLINING=1: bare --bridge takes the inliner", w == ON, (w, e))
        w, e = choose(vt, True, True, big, "1")
        C.check("VS_INLINING=1: --serve past the bound keeps it, no line", w == ON and e == "", (w, e))
        w, e = choose(vt, True, True, small, "0")
        C.check("VS_INLINING=0: --serve runs without", w == [], (w, e))

        pa = vt.parse_args(["--serve", "p.wasm"])
        C.check("parse_args --serve: bridge and serve", pa[5:8] == (True, True, "p.wasm"), pa)
        pa = vt.parse_args(["--bridge", "p.wasm"])
        C.check("parse_args --bridge: bridge, not serve", pa[5:8] == (True, False, "p.wasm"), pa)

        fake = os.path.join(tmp, "wasmtime")
        with open(fake, "w") as f:
            f.write('#!/bin/sh\nprintf \'%s\\n\' "$@" > "$ARGV_FILE"\n')
        os.chmod(fake, 0o755)
        w, rc, e = run_words(fake, "--bridge", small, tmp)
        C.check("end to end: `vs-term --bridge` hands wasmtime no -C inlining=y", w == [] and rc == 0, (w, rc, e))
        w, rc, e = run_words(fake, "--serve", small, tmp)
        C.check("end to end: `vs-term --serve` hands wasmtime -C inlining=y", w == ON and rc == 0, (w, rc, e))
        w, rc, e = run_words(fake, "--serve", big, tmp)
        C.check("end to end: `vs-term --serve` past the bound hands wasmtime none, says so on stderr",
                w == [] and rc == 0 and "past THE INLINER" in e, (w, rc, e))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    C.done()


if __name__ == "__main__":
    main()
