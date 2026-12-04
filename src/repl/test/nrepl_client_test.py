#!/usr/bin/env python3
"""nrepl_client_test.py — the nREPL server end to end over TCP: vs/repl/vs-nrepl and the engine (vs/repl/nrepl.vs).

    python3 vs/repl/test/nrepl_client_test.py [-v] [-k PATTERN]

Compiles vs/repl/nrepl.vs once (or ENGINE=<nrepl.wasm>), starts the host on a free port per test, and talks to it:
with a wire client written here (every reply asserted as decoded from the socket), with babashka's own bencode
(`bencode.core`, an independent implementation) and with clojure-mcp-light's `clj-nrepl-eval` when present.

Summary line: NREPL-CLIENT: tests=N pass=P fail=F; exit 0 only when F = 0. Python 3 standard library only.
"""
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import traceback

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.realpath(__file__))
VSROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
HOST = os.path.join(VSROOT, "src", "repl", "vs-nrepl")
sys.path.insert(0, os.path.join(VSROOT, "src", "repl"))
import engine  # noqa: E402

ENGINE = None
TMP = None


class Server:
    def __init__(self, env=None, cwd=None, args=()):
        self.dir = tempfile.mkdtemp(prefix="srv-", dir=TMP)
        self.port_file = os.path.join(self.dir, ".nrepl-port")
        self.proc = subprocess.Popen([HOST, "--engine", ENGINE, "--port-file", self.port_file] + list(args),
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=cwd or self.dir,
                                     env=dict(os.environ, **(env or {})))
        self.banner = self.proc.stdout.readline().decode()
        self.port = int(open(self.port_file).read())

    def stop(self):
        if self.proc.poll() is None:
            self.proc.terminate()
        try:
            self.proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        self.stderr = self.proc.stderr.read().decode()


class Client:
    """a wire client: requests out, every reply decoded from the socket"""

    def __init__(self, port):
        self.s = socket.create_connection(("127.0.0.1", port))
        self.buf = b""
        self.seen = []
        self.n = 0

    def send(self, **m):
        m = {k.replace("_", "-"): v for k, v in m.items()}
        if "id" not in m:
            self.n += 1
            m["id"] = "r%d" % self.n
        self.s.sendall(engine.bencode(m))
        return m["id"]

    def _more(self, deadline):
        self.s.settimeout(max(0.05, deadline - time.time()))
        data = self.s.recv(65536)
        if not data:
            raise AssertionError("the server closed the connection")
        self.buf += data

    def replies(self, rid, timeout=20.0):
        """every reply to request rid up to and including its status done"""
        out = []
        deadline = time.time() + timeout
        while True:
            while True:
                try:
                    m, j = engine.bdecode(self.buf)
                except engine.Incomplete:
                    break
                self.buf = self.buf[j:]
                m = {engine.text(k): v for k, v in m.items()}
                self.seen.append(m)
            mine = [m for m in self.seen if engine.text(m.get("id")) == rid]
            if any(b"done" in (m.get("status") or []) for m in mine):
                self.seen = [m for m in self.seen if engine.text(m.get("id")) != rid]
                return [{k: decode_all(v) for k, v in m.items()} for m in mine]
            if time.time() > deadline:
                raise AssertionError("no done for %s: %r" % (rid, mine))
            self._more(deadline)

    def call(self, **m):
        return self.replies(self.send(**m))

    def close(self):
        self.s.close()


def decode_all(v):
    if isinstance(v, bytes):
        return v.decode("utf-8", "replace")
    if isinstance(v, list):
        return [decode_all(x) for x in v]
    if isinstance(v, dict):
        return {engine.text(k): decode_all(x) for k, x in v.items()}
    return v


def statuses(rs):
    return [s for r in rs for s in r.get("status", [])]


def values(rs):
    return [r["value"] for r in rs if "value" in r]


def with_server(f):
    def run():
        srv = Server()
        try:
            f(srv)
        finally:
            srv.stop()
    run.__name__ = f.__name__
    return run


# ── the tests ───────────────────────────────────────────────────────────────────────────────────────────────────

@with_server
def test_banner_and_port_file(srv):
    assert srv.banner.startswith("nREPL server started on port %d on host 127.0.0.1 - nrepl://127.0.0.1:%d"
                                 % (srv.port, srv.port)), srv.banner


def test_port_file_removed_on_exit():
    srv = Server()
    srv.stop()
    assert not os.path.exists(srv.port_file)


@with_server
def test_the_session_flow_on_the_wire(srv):
    """connect -> clone -> eval -> eval with state -> complete -> interrupt -> close, every reply asserted"""
    c = Client(srv.port)
    try:
        r = c.call(op="clone", id="1")
        assert len(r) == 1 and r[0]["id"] == "1" and r[0]["status"] == ["done"], r
        sid = r[0]["new-session"]

        r = c.call(op="eval", id="2", session=sid, code="(def x 41)")
        assert r == [{"id": "2", "session": sid, "ns": "user", "value": "#'user/x"},
                     {"id": "2", "session": sid, "status": ["done"]}], r

        r = c.call(op="eval", id="3", session=sid, code='(println "hello") (inc x)')
        assert r == [{"id": "3", "session": sid, "out": "hello\n"},
                     {"id": "3", "session": sid, "ns": "user", "value": "nil"},
                     {"id": "3", "session": sid, "ns": "user", "value": "42"},
                     {"id": "3", "session": sid, "status": ["done"]}], r

        r = c.call(op="complete", id="4", session=sid, prefix="inc")
        cands = [x["candidate"] for x in r[0]["completions"]]
        assert "inc" in cands and r[0]["status"] == ["done"], r

        c.send(op="eval", id="5", session=sid, code="(loop [i 0] (recur (inc i)))")
        time.sleep(1.0)
        c.send(op="interrupt", id="6", session=sid, interrupt_id="5")
        r5 = c.replies("5")
        r6 = c.replies("6")
        assert r5 == [{"id": "5", "session": sid, "status": ["interrupted"]},
                      {"id": "5", "session": sid, "status": ["done"]}], r5
        assert r6 == [{"id": "6", "session": sid, "status": ["done"]}], r6

        r = c.call(op="eval", id="7", session=sid, code="[x *1]")
        assert values(r) == ["[41 42]"], r

        r = c.call(op="close", id="8", session=sid)
        assert r == [{"id": "8", "session": sid, "status": ["session-closed", "done"]}], r
        r = c.call(op="eval", id="9", session=sid, code="1")
        assert statuses(r) == ["error", "unknown-session", "done"], r
    finally:
        c.close()


@with_server
def test_interrupt_when_idle_is_session_idle(srv):
    c = Client(srv.port)
    try:
        sid = c.call(op="clone")[0]["new-session"]
        assert statuses(c.call(op="interrupt", session=sid, interrupt_id="nope")) == ["session-idle", "done"]
    finally:
        c.close()
    srv.stop()
    assert "rebuilding" not in srv.stderr, srv.stderr


@with_server
def test_a_trap_answers_the_eval_and_keeps_the_session(srv):
    c = Client(srv.port)
    try:
        sid = c.call(op="clone")[0]["new-session"]
        c.call(op="eval", session=sid, code="(def keep-me 3) (defn deep [n] (deep (inc n)))")
        r = c.replies(c.send(op="eval", session=sid, code="(deep 0)"), timeout=90)
        assert any("wasm trap: call stack exhausted" in m.get("err", "") for m in r), r
        assert statuses(r) == ["eval-error", "done"], r
        assert values(c.call(op="eval", session=sid, code="keep-me")) == ["3"]
    finally:
        c.close()


@with_server
def test_two_connections_share_the_runtime_not_the_session(srv):
    a, b = Client(srv.port), Client(srv.port)
    try:
        sa = a.call(op="clone")[0]["new-session"]
        sb = b.call(op="clone")[0]["new-session"]
        a.call(op="eval", session=sa, code="(def shared 7) (+ 1 1)")
        b.call(op="eval", session=sb, code="(+ 2 2)")
        assert values(b.call(op="eval", session=sb, code="shared")) == ["7"]
        assert values(a.call(op="eval", session=sa, code="*1")) == ["2"]
        ls = a.call(op="ls-sessions")[0]["sessions"]
        assert sa in ls and sb in ls, ls
    finally:
        a.close()
        b.close()


@with_server
def test_requests_queue_while_an_eval_runs(srv):
    c = Client(srv.port)
    try:
        sid = c.call(op="clone")[0]["new-session"]
        r1 = c.send(op="eval", session=sid, code="(reduce + (range 50000))")
        r2 = c.send(op="eval", session=sid, code="(+ 1 2)")
        r3 = c.send(op="describe")
        assert values(c.replies(r1, timeout=60)) == ["1249975000"]
        assert values(c.replies(r2)) == ["3"]
        assert "eval" in c.replies(r3)[0]["ops"]
    finally:
        c.close()


@with_server
def test_a_split_frame_is_reassembled(srv):
    c = Client(srv.port)
    try:
        wire = engine.bencode({"op": "eval", "id": "split", "code": "(* 6 7)"})
        for i in range(len(wire)):
            c.s.sendall(wire[i:i + 1])
            time.sleep(0.002)
        assert values(c.replies("split")) == ["42"]
    finally:
        c.close()


@with_server
def test_describe_info_lookup_load_file(srv):
    c = Client(srv.port)
    try:
        d = c.call(op="describe")[0]
        assert {"clone", "close", "describe", "eval", "load-file", "interrupt", "stdin", "info", "complete",
                "ls-sessions"} <= set(d["ops"]), d
        sid = c.call(op="clone")[0]["new-session"]
        r = c.call(op="load-file", session=sid, file='(ns demo.lf) (defn twice "Doubles." [x] (* 2 x))',
                   file_path="/tmp/demo/lf.vs", file_name="lf.vs")
        assert values(r) == ["nil", "#'demo.lf/twice"], r
        i = c.call(op="info", session=sid, ns="demo.lf", sym="twice")[0]
        assert (i["doc"], i["arglists-str"], i["ns"], i["name"]) == ("Doubles.", "[x]", "demo.lf", "twice"), i
        assert c.call(op="lookup", session=sid, sym="map")[0]["info"]["ns"] == "clojure.core"
    finally:
        c.close()


@with_server
def test_babashka_bencode_client(srv):
    """an independent bencode implementation (babashka's bencode.core) drives a session"""
    if not shutil.which("bb"):
        raise SkipTest("bb not on PATH")
    script = r"""
(require '[bencode.core :as b])
(import '[java.net Socket] '[java.io PushbackInputStream])
(let [s (Socket. "127.0.0.1" PORT)
      in (PushbackInputStream. (.getInputStream s))
      out (.getOutputStream s)
      str* (fn [x] (if (bytes? x) (String. x "UTF-8") x))
      req (fn [m] (b/write-bencode out m) (.flush out)
                  (loop [acc []]
                    (let [r (into {} (map (fn [[k v]] [k (if (sequential? v) (mapv str* v) (str* v))]) (b/read-bencode in)))
                          acc (conj acc r)]
                      (if (some #{"done"} (get r "status")) acc (recur acc)))))
      sid (get (first (req {"op" "clone" "id" "1"})) "new-session")]
  (req {"op" "eval" "id" "2" "session" sid "code" "(defn f [n] (* n 10))"})
  (println (pr-str (keep #(get % "value") (req {"op" "eval" "id" "3" "session" sid "code" "(map f [1 2 3])"}))))
  (.close s))
""".replace("PORT", str(srv.port))
    r = subprocess.run(["bb", "-e", script], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
    assert r.returncode == 0, r.stderr.decode()
    assert r.stdout.decode().strip() == '("(10 20 30)")', r.stdout


@with_server
def test_clj_nrepl_eval_client(srv):
    """clojure-mcp-light's nREPL eval client (clj-nrepl-eval: $CLJ_NREPL_EVAL, else on PATH)"""
    tool = os.environ.get("CLJ_NREPL_EVAL") or shutil.which("clj-nrepl-eval")
    if not tool or not os.path.exists(tool):
        raise SkipTest("no clj-nrepl-eval (set CLJ_NREPL_EVAL or put it on PATH)")
    r = subprocess.run([tool, "-p", str(srv.port), "(str \"vs\" (+ 40 2))"], stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, timeout=120)
    out = r.stdout.decode() + r.stderr.decode()
    if "Missing classpath entries" in out:
        raise SkipTest("clj-nrepl-eval's classpath is not installed here")
    assert '"vs42"' in out, out


MARKER = "\u2026 [output truncated at %d bytes]"


@with_server
def test_an_infinite_seq_returns_promptly_with_the_marker(srv):
    """OUTPUT-CONTROL.md: evaluating (range) prints a bounded value and answers done; the session goes on"""
    c = Client(srv.port)
    try:
        sid = c.call(op="clone")[0]["new-session"]
        t0 = time.time()
        r = c.replies(c.send(op="eval", session=sid, code="(range)"), timeout=30)
        took = time.time() - t0
        v = values(r)
        assert len(v) == 1 and v[0].startswith("(0 1 2 3 4 5 ") and v[0].endswith(MARKER % 65536), v[0][-80:]
        assert v[0].count("output truncated") == 1
        assert len(v[0].encode()) <= 65536 + len((MARKER % 65536).encode())
        assert statuses(r) == ["done"], r
        assert took < 20, took
        c.call(op="eval", session=sid, code="(set! *print-length* 3)")
        assert values(c.call(op="eval", session=sid, code="(range)")) == ["(0 1 2 ...)"]
        assert values(c.call(op="eval", session=sid, code="(+ 1 1)")) == ["2"]
    finally:
        c.close()


@with_server
def test_out_is_cut_once_and_the_eval_is_stopped(srv):
    """OUTPUT-CONTROL.md §5.2: an evaluation printing past *output-limit* gets the marker once in its out stream and
    is stopped — err + ex vs.repl/OutputLimit + eval-error, then the input's later forms, then done — and a loop of a
    billion iterations stops at the limit instead of running on; the next evaluation prints again"""
    c = Client(srv.port)
    try:
        sid = c.call(op="clone")[0]["new-session"]
        c.call(op="eval", session=sid, code="(set! *output-limit* 300)")
        t0 = time.time()
        r = c.replies(c.send(op="eval", session=sid, code="(dotimes [i 1000000000] (println i)) :ok"), timeout=60)
        took = time.time() - t0
        out = "".join(m["out"] for m in r if "out" in m)
        assert out.count("output truncated") == 1, out[-200:]
        assert out.endswith((MARKER % 300) + "\n"), out[-80:]
        assert len(out.encode()) <= 300 + 2 + len((MARKER % 300).encode())
        errs = "".join(m["err"] for m in r if "err" in m)
        assert errs.startswith("Execution error: output limit reached: the evaluation was stopped after 300 bytes"), errs
        assert [m["ex"] for m in r if "ex" in m] == ["vs.repl/OutputLimit"], r
        assert values(r) == [":ok"] and statuses(r) == ["eval-error", "done"], r[-4:]
        assert took < 20, took
        r = c.call(op="eval", session=sid, code='(println "again")')
        assert "".join(m["out"] for m in r if "out" in m) == "again\n"
    finally:
        c.close()


@with_server
def test_pr_str_of_an_infinite_seq_answers(srv):
    """OUTPUT-CONTROL.md §2 (a VS extension): (pr-str (range)) answers *output-limit* bytes and the marker"""
    c = Client(srv.port)
    try:
        sid = c.call(op="clone")[0]["new-session"]
        r = c.replies(c.send(op="eval", session=sid, code="(count (pr-str (range)))"), timeout=30)
        assert values(r) == ["65571"] and statuses(r) == ["done"], r   # in chars (UP1 A1): the marker is 35 chars, 37 bytes
        c.call(op="eval", session=sid, code="(set! *output-limit* 40)")
        assert values(c.call(op="eval", session=sid, code="(count (pr-str (range)))")) == ["72"]   # 40 + the 32-char (34-byte) marker
    finally:
        c.close()


@with_server
def test_binding_is_per_eval_and_does_not_leak(srv):
    """OUTPUT-CONTROL.md §7: a binding holds for its eval only — not the session after, not another session"""
    c = Client(srv.port)
    try:
        a = c.call(op="clone")[0]["new-session"]
        b = c.call(op="clone")[0]["new-session"]
        r = c.call(op="eval", session=a, code="(binding [*print-length* 2] (println (range)) (pr-str (range)))")
        assert "".join(m["out"] for m in r if "out" in m) == "(0 1 ...)\n", r
        assert values(r) == ['"(0 1 ...)"'], r
        assert values(c.call(op="eval", session=a, code="(range 4)")) == ["(0 1 2 3)"]
        c.call(op="eval", session=a, code='(push-thread-bindings {"*print-length*" 1})')
        assert values(c.call(op="eval", session=b, code="(range 4)")) == ["(0 1 2 3)"]
        assert values(c.call(op="eval", session=a, code="(range 4)")) == ["(0 1 2 3)"]
    finally:
        c.close()


@with_server
def test_settings_and_clones_survive_a_rebuild(srv):
    """OUTPUT-CONTROL.md §7: a rebuilt engine replays the journal — the set!s, and each clone from its parent — so
    every session keeps its settings"""
    c = Client(srv.port)
    try:
        a = c.call(op="clone")[0]["new-session"]
        c.call(op="eval", session=a, code="(set! *print-length* 2) (defn deep [n] (deep (inc n)))")
        b = c.call(op="clone", session=a)[0]["new-session"]
        c.call(op="eval", session=b, code="(set! *print-level* 1)")
        r = c.replies(c.send(op="eval", session=a, code="(deep 0)"), timeout=90)
        assert statuses(r) == ["eval-error", "done"], r
        assert values(c.call(op="eval", session=a, code="[(range 5) [1 [2]]]")) == ["[(0 1 ...) [1 [2]]]"]
        assert values(c.call(op="eval", session=b, code="[(range 5) [1 [2]]]")) == ["[# #]"]
        assert values(c.call(op="eval", session=b, code="*print-length*")) == ["2"]
    finally:
        c.close()


def wait_for(pred, timeout=20.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        if pred():
            return True
        time.sleep(0.1)
    return pred()


def test_watch_reloads_an_edited_file():
    """--watch DIR (the old valuescript-nrepl --watch): an edit to a watched file is re-read into the vs src registry
    and evaluated into the instance; src / src-defs / src! are bound over that registry, src!'s own write is not
    re-read, and a JavaScript file is announced, not evaluated (the old watcher's SOURCE_EXTENSIONS)"""
    proj = tempfile.mkdtemp(prefix="watch-", dir=TMP)
    f = os.path.join(proj, "wa.vs")
    with open(f, "w") as fh:
        fh.write("(ns w.a)\n(defn x [] 1)\n")
    srv = Server(env={"VS_SRC_CACHE": os.path.join(proj, ".registry")}, args=["--watch", proj])
    lines = []
    threading.Thread(target=lambda: [lines.append(l.decode()) for l in iter(srv.proc.stdout.readline, b"")],
                     daemon=True).start()
    c = Client(srv.port)
    try:
        sid = c.call(op="clone")[0]["new-session"]
        assert values(c.call(op="eval", session=sid, code='(load-file "%s")' % f)) == ["#'w.a/x"]
        assert values(c.call(op="eval", session=sid, code="(w.a/x)")) == ["1"]
        assert wait_for(lambda: "[watch] watching %s\n" % proj in lines), lines

        with open(f, "w") as fh:
            fh.write("(ns w.a)\n(defn x [] 2)\n(defn y [] 3)\n")
        assert wait_for(lambda: "[watch] reloaded %s\n" % f in lines), lines
        assert values(c.call(op="eval", session=sid, code="[(w.a/x) (w.a/y)]")) == ["[2 3]"]
        assert values(c.call(op="eval", session=sid, code="(src 'w.a 'x)")) == ['"(defn x [] 2)"']
        assert values(c.call(op="eval", session=sid, code="(src-defs 'w.a)")) == ['["x" "y"]']

        r = c.call(op="eval", session=sid, code='(src! \'w.a \'y [] "(defn   y [] 30)")')
        assert statuses(r) == ["done"], r
        # the def src! wrote is formatted (vs.vsfmt: a defn's body on its own line); every other byte is kept
        assert open(f).read() == "(ns w.a)\n(defn x [] 2)\n(defn y []\n  30)\n", open(f).read()
        js = os.path.join(proj, "m.js")
        with open(js, "w") as fh:
            fh.write("export const m = 1;\n")
        assert wait_for(lambda: "[watch] reloaded %s\n" % js in lines), lines
        assert values(c.call(op="eval", session=sid, code="(src 'w.a 'y)")) == ['"(defn y []\\n  30)"']
    finally:
        c.close()
        srv.stop()
    assert [l for l in lines if l.startswith("[watch] reloaded")] == \
        ["[watch] reloaded %s\n" % f, "[watch] reloaded %s\n" % js], lines
    assert "[watch] error" not in srv.stderr, srv.stderr


def calva_bencode(v):
    """Calva 2.0.600's encoder (src/nrepl/bencode.ts): dictionary keys in INSERTION order (not sorted), booleans
    as i1e / i0e, null and undefined as i0e — so the bytes below are the bytes Calva writes"""
    if v is None:
        v = 0
    if isinstance(v, bool):
        v = 1 if v else 0
    if isinstance(v, int):
        return b"i%de" % v
    if isinstance(v, str):
        v = v.encode()
        return b"%d:%s" % (len(v), v)
    if isinstance(v, list) and all(isinstance(x, tuple) for x in v):      # a dictionary as ordered pairs
        return b"d" + b"".join(calva_bencode(k) + calva_bencode(x) for k, x in v) + b"e"
    return b"l" + b"".join(calva_bencode(x) for x in v) + b"e"


@with_server
def test_calva_connect_and_use_byte_for_byte(srv):
    """SIMULATED Calva (VS Code is not on this machine): the requests Calva 2.0.600 sends, rebuilt from its source
    (src/nrepl/index.ts NReplClient.create / NReplSession eval, loadFile, complete, info, interrupt, close;
    src/evaluate.ts evaluateCode and interruptAllEvaluations) and written with its encoder"""
    c = Client(srv.port)

    def raw(pairs):
        c.s.sendall(calva_bencode(pairs))
        return dict(pairs)["id"] if "id" in dict(pairs) else None

    try:
        # the handshake: eval *ns* (no session), then on done clone, then on new-session describe verbose
        r = c.replies(raw([("op", "eval"), ("code", "*ns*"), ("id", "1")]))
        assert values(r) == ["user"] and r[0]["ns"] == "user" and statuses(r) == ["done"], r
        r = c.replies(raw([("op", "clone"), ("client-name", "Calva"), ("client-version", "2.0.600"), ("id", "2")]))
        sid = r[0]["new-session"]
        r = c.replies(raw([("op", "describe"), ("id", "3"), ("verbose", True), ("session", sid)]))
        ops = r[0]["ops"]
        for op in ("clone", "interrupt", "stdin", "load-file", "complete", "info", "ls-sessions"):
            assert op in ops, (op, ops)            # what Calva's session.supports(op) checks before sending
        assert "classpath" not in ops               # so readRuntimeConfigs sends nothing

        # evaluate top-level forms from an editor (evaluate.ts: file, line, column; pprint on by default)
        def ev(rid, code):
            return c.replies(raw([("id", rid), ("op", "eval"), ("ns", "user"), ("session", sid), ("code", code),
                                  ("file", "/proj/src/demo.vs"), ("line", 3), ("column", 1), ("pprint", True)]))
        assert values(ev("4", '(defn greet "Says hi." [n] (str "hi " n))')) == ["#'user/greet"]
        assert values(ev("5", '(greet "calva")')) == ['"hi calva"']

        # load the current file (index.ts loadFile: camelCase opts spread first, then the op's own keys)
        r = c.replies(raw([("fileName", "util.vs"), ("filePath", "/proj/src/demo/util.vs"), ("pprint", True),
                           ("op", "load-file"), ("session", sid),
                           ("file", '(ns demo.util)\n(defn twice [x] (* 2 x))\n(twice 21)'), ("id", "6"),
                           ("file-name", "util.vs"), ("file-path", "/proj/src/demo/util.vs")]))
        assert values(r) == ["nil", "#'demo.util/twice", "42"], r

        # completion and hover: complete sends the prefix as `symbol`, context undefined -> i0e
        r = c.replies(raw([("op", "complete"), ("ns", "user"), ("symbol", "gre"), ("id", "7"), ("session", sid),
                           ("context", None)]))
        assert {"candidate": "greet", "type": "var"} in r[0]["completions"], r
        r = c.replies(raw([("op", "info"), ("ns", "user"), ("symbol", "greet"), ("id", "8"), ("session", sid)]))
        assert (r[0]["doc"], r[0]["arglists-str"]) == ("Says hi.", "[n]"), r

        # interrupt a runaway eval the way Calva's command does: the JVM probe FIRST (awaited), then interrupt
        raw([("id", "9"), ("op", "eval"), ("ns", "user"), ("session", sid), ("code", "(loop [i 0] (recur (inc i)))"),
             ("file", "/proj/src/demo.vs"), ("line", 9), ("column", 1), ("pprint", True)])
        time.sleep(1.0)
        r = c.replies(raw([("id", "10"), ("op", "eval"), ("ns", "user"), ("session", sid),
                           ("code", '(System/getProperty "java.version")'), ("pprint", False)]))
        assert values(r) == ["nil"], r              # javaVersion null: Calva skips the attach-self check
        raw([("op", "interrupt"), ("session", sid), ("interrupt-id", "9"), ("id", "11")])
        assert [x.get("status") for x in c.replies("9")] == [["interrupted"], ["done"]]
        assert statuses(c.replies("11")) == ["done"]
        assert values(ev("12", '(greet "again")')) == ['"hi again"']

        # disconnect: close carries no id
        raw([("op", "close"), ("session", sid)])
        deadline = time.time() + 10
        while not any(b"session-closed" in (m.get("status") or []) for m in c.seen):
            try:
                m, j = engine.bdecode(c.buf)
                c.buf = c.buf[j:]
                c.seen.append({engine.text(k): v for k, v in m.items()})
                continue
            except engine.Incomplete:
                pass
            assert time.time() < deadline, c.seen
            c._more(deadline)
    finally:
        c.close()


class SkipTest(Exception):
    pass


TESTS = [v for k, v in sorted(globals().items()) if k.startswith("test_")]


def main():
    global ENGINE, TMP
    args = sys.argv[1:]
    verbose = "-v" in args
    pat = args[args.index("-k") + 1] if "-k" in args else None
    TMP = tempfile.mkdtemp(prefix="vs-nrepl-test-")
    ENGINE = os.environ.get("ENGINE")
    if not ENGINE:
        ENGINE = os.path.join(TMP, "nrepl.wasm")
        r = subprocess.run([os.path.join(VSROOT, "bin", "vs"), "compile", os.path.join(VSROOT, "src", "repl", "nrepl.vs"),
                            "-o", ENGINE], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if r.returncode != 0:
            sys.stderr.write(r.stderr.decode(errors="replace"))
            print("NREPL-CLIENT: the engine did not compile (rc %d)" % r.returncode)
            sys.exit(1)
    passed = failed = skipped = 0
    for t in TESTS:
        if pat and pat not in t.__name__:
            continue
        t0 = time.time()
        try:
            t()
            passed += 1
            if verbose:
                print("PASS  %-60s %.1fs" % (t.__name__, time.time() - t0))
        except SkipTest as e:
            skipped += 1
            print("SKIP  %-60s %s" % (t.__name__, e))
        except Exception:
            failed += 1
            print("FAIL  %s\n%s" % (t.__name__, traceback.format_exc()))
    print("NREPL-CLIENT: tests=%d pass=%d fail=%d skip=%d" % (passed + failed + skipped, passed, failed, skipped))
    sys.exit(0 if failed == 0 and passed > 0 else 1)


if __name__ == "__main__":
    main()
