#!/usr/bin/env python3
"""compile_cache_test.py — vs-term's compile cache (vs/term/hosts/wasmtime/vs-term compile_vs / compile_key).

    python3 vs/term/test/compile_cache_test.py [-v]

The REPL's engines (vs/repl/repl.vs, nrepl.vs) are compiled through compile_vs into ~/.cache/vs-term. The cache was
keyed by the program's own source alone, so an edit to a library it requires (vs/src/vs/repl/session.vs) or a new
landing of the builder kept serving the old engine (vs/repl/OUTPUT-CONTROL.md, defect sweep). The key is now every
source the module is compiled from plus the builder and the core. These tests pin it: unchanged inputs are a cache
hit (no compile), and an edit to a transitively required source, the builder or the core is a miss (one compile).

Most cases run compile_vs over a scratch tree whose `bin/vs` is a bash stub that writes its -o file and logs each
call; one case compiles a real program with the repository's own vs/bin/vs, twice.

Summary line: COMPILE-CACHE-TEST: tests=N pass=P fail=F; exit 0 only when F = 0. Python 3 standard library only.
"""
import importlib.machinery
import importlib.util
import os
import shutil
import sys
import tempfile
import time
import traceback

sys.dont_write_bytecode = True   # the host is loaded by path: leave no __pycache__ in the tree
HERE = os.path.dirname(os.path.realpath(__file__))
VSROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
HOST = os.path.join(VSROOT, "src", "term", "hosts", "wasmtime", "vs-term")


def load_host():
    loader = importlib.machinery.SourceFileLoader("vs_term", HOST)
    spec = importlib.util.spec_from_loader("vs_term", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


vt = load_host()

STUB = """#!/bin/bash
# a stand-in for vs/bin/vs: `vs compile <src> -o <out>` writes <out> and logs the call
echo "$2" >> "$(dirname "$0")/../calls.log"
printf 'wasm' > "$4"
"""


class Tree:
    """a scratch vs root: bin/vs (the stub), src/ libraries, the builder and the core, a program, a cache"""

    def __init__(self):
        self.root = tempfile.mkdtemp(prefix="vs-term-cache-")
        self.cache = os.path.join(self.root, "cache")
        os.makedirs(os.path.join(self.root, "bin"))
        self.vs = os.path.join(self.root, "bin", "vs")
        self.write("bin/vs", STUB)
        os.chmod(self.vs, 0o755)
        self.write("src/demo/app_lib.vs", '(ns demo.app-lib\n  (:require [demo.deep :as d]))\n(defn f [] (d/g))\n')
        self.write("src/demo/deep.vs", "(ns demo.deep)\n(defn g [] 1)\n")
        self.write("src/demo/unrelated.vs", "(ns demo.unrelated)\n(defn h [] 2)\n")
        self.write("src/vs/kernel/wasm/valuescript.wasm", "builder-1")
        self.write("src/vs/kernel/wasm/valuescript-core.wasm", "core-1")
        self.prog = self.write("prog/app.vs",
                               ';; (ns demo.unrelated) — a comment, not the ns form\n'
                               '(ns app\n  "uses demo.app-lib"\n  (:require [clojure.string :as str]\n'
                               '            [demo.app-lib :as lib]))\n(println (lib/f))\n')

    def write(self, rel, text):
        p = os.path.join(self.root, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as f:
            f.write(text)
        return p

    def calls(self):
        p = os.path.join(self.root, "calls.log")
        return open(p).read().splitlines() if os.path.exists(p) else []

    def compile(self):
        return vt.compile_vs(self.prog)

    def close(self):
        shutil.rmtree(self.root, ignore_errors=True)


class Env:
    """os.environ for the duration: VS -> the tree's stub, XDG_CACHE_HOME -> its cache, the artifact paths unset"""

    def __init__(self, **kv):
        self.kv = kv

    def __enter__(self):
        self.saved = {k: os.environ.get(k) for k in list(self.kv) + ["VALUESCRIPT_PATH", "VALUESCRIPT_CORE_PATH"]}
        for k in ("VALUESCRIPT_PATH", "VALUESCRIPT_CORE_PATH"):
            os.environ.pop(k, None)
        os.environ.update(self.kv)

    def __exit__(self, *a):
        for k, v in self.saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


def with_tree(body):
    t = Tree()
    try:
        with Env(VS=t.vs, XDG_CACHE_HOME=t.cache):
            body(t)
    finally:
        t.close()


def test_inputs_are_the_transitive_requires():
    def body(t):
        ins = [os.path.relpath(f, t.root) for f in vt.program_inputs(t.prog, t.root)]
        assert ins == ["prog/app.vs", "src/demo/app_lib.vs", "src/demo/deep.vs"], ins
    with_tree(body)


def test_unchanged_inputs_are_a_cache_hit():
    def body(t):
        a = t.compile()
        b = t.compile()
        assert a == b and os.path.exists(a), (a, b)
        assert len(t.calls()) == 1, t.calls()
    with_tree(body)


def test_an_edit_to_a_required_library_recompiles():
    def body(t):
        a = t.compile()
        t.write("src/demo/deep.vs", "(ns demo.deep)\n(defn g [] 42)\n")    # two requires away
        b = t.compile()
        assert a != b and len(t.calls()) == 2, (a, b, t.calls())
        t.write("src/demo/deep.vs", "(ns demo.deep)\n(defn g [] 1)\n")     # back as it was: the first build again
        assert t.compile() == a and len(t.calls()) == 2, t.calls()
    with_tree(body)


def test_an_unrelated_edit_is_still_a_hit():
    def body(t):
        a = t.compile()
        t.write("src/demo/unrelated.vs", "(ns demo.unrelated)\n(defn h [] 3)\n")   # named only in a comment
        assert t.compile() == a and len(t.calls()) == 1, t.calls()
    with_tree(body)


def test_a_new_builder_or_core_recompiles():
    def body(t):
        a = t.compile()
        t.write("src/vs/kernel/wasm/valuescript.wasm", "builder-2")          # a landing
        b = t.compile()
        t.write("src/vs/kernel/wasm/valuescript-core.wasm", "core-2")
        c = t.compile()
        assert len({a, b, c}) == 3 and len(t.calls()) == 3, (a, b, c, t.calls())
    with_tree(body)


def test_valuescript_path_selects_the_builder_keyed():
    def body(t):
        a = t.compile()
        land = t.write("land/valuescript.wasm", "builder-landed")
        t.write("land/valuescript-core.wasm", "core-landed")
        os.environ["VALUESCRIPT_PATH"] = land
        b = t.compile()
        assert a != b and len(t.calls()) == 2, (a, b, t.calls())
        assert t.compile() == b and len(t.calls()) == 2, t.calls()
    with_tree(body)


def test_the_real_compile_is_cached():
    cache = tempfile.mkdtemp(prefix="vs-term-cache-real-")
    src = os.path.join(cache, "hello.vs")
    with open(src, "w") as f:
        f.write('(println "hi")\n')
    try:
        with Env(VS=os.path.join(VSROOT, "bin", "vs"), XDG_CACHE_HOME=cache):
            t0 = time.time()
            a = vt.compile_vs(src)
            first = time.time() - t0
            m = os.path.getmtime(a)
            t0 = time.time()
            b = vt.compile_vs(src)
            second = time.time() - t0
            assert a == b and os.path.getmtime(b) == m, (a, b)
            assert second < first, (first, second)
    finally:
        shutil.rmtree(cache, ignore_errors=True)


TESTS = [v for k, v in sorted(globals().items()) if k.startswith("test_")]


def main():
    verbose = "-v" in sys.argv[1:]
    passed = failed = 0
    for t in TESTS:
        try:
            t()
            passed += 1
            if verbose:
                print("  PASS %s" % t.__name__)
        except Exception:
            failed += 1
            print("  FAIL %s" % t.__name__)
            traceback.print_exc()
    print("COMPILE-CACHE-TEST: tests=%d pass=%d fail=%d" % (passed + failed, passed, failed))
    sys.exit(0 if failed == 0 else 1)


if __name__ == "__main__":
    main()
