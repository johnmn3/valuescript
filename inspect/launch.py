#!/usr/bin/env python3
"""vs/inspect/launch.py — `vs inspect`: eve's local network and its dashboard.

Starts eve's local network as one child process — `bb net:local --no-open --no-build` from eve's tree (VS_INSPECT_EVE,
default the eve/ beside vs/): an atom broker (eve.net.broker) and a blob store (eve.net.store) in that process, three
thread servers (eve.thread.server, one process each; thread server 0 is also the app host) — reads its ready line
for the addresses, the domain and the run's API key, then serves the dashboard page — the program
vs/inspect/dashboard.vs on the browser page host (dom.js, worker.js) — and opens the browser. The page is the network's
last node: it reads and writes the broker's atoms itself, every block direct from the store by a presigned URL.
babashka (`bb`) must be on PATH.

    python3 vs/inspect/launch.py <dashboard.wasm> [port] [--open]        (`vs inspect` compiles and runs this)

What this process answers the page (its own origin only — the Host its loopback address, a POST's Origin its own):
  /                   the page (page.html with the network's settings: window.__INSPECT__)
  /api/topology       every node — pid, url, alive, uptime — and what each one's /health answers
  /api/store          the store's /health (its PUT count)
  /api/broker-log     the network's own output (bb net:local's lines)
  POST /api/eval      {code} -> a fresh `vs -e` over it: {rc out err ms}
  POST /api/job       {x} -> eve.thread.probe/who submitted to the thread pool by name: {state ran y ms}
Everything else is the browser host's (serve.py): /program.wasm, dom.js, worker.js.

Ctrl+C (or SIGTERM) stops the network: its process group, the thread servers included."""
import collections
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.request

HERE = os.path.dirname(os.path.realpath(__file__))
VSROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(VSROOT, "term", "hosts", "browser"))
import serve              # noqa: E402  (the browser page host's server)

EVE = os.environ.get("VS_INSPECT_EVE") or os.path.join(os.path.dirname(VSROOT), "eve")
THREADS = 3
STARTED = time.time()
NODES = {}                                                      # id -> {name kind url pid started program health}
NET = {"proc": None, "log": collections.deque(maxlen=400), "ready": None, "key": None, "domain": None}

# a job from the page: eve.thread.probe/who submitted to the :work pool by name, from a member that runs no threads
JOB_CLJ = """
(require '[babashka.classpath :as cp] '[clojure.edn :as edn] '[clojure.string :as str])
(cp/add-classpath (str/join ":" (map (fn [r] (str (System/getProperty "user.dir") "/" r))
                                     (cons "src" (:bb (edn/read-string (slurp "hosts.edn")))))))
(require '[eve.thread.domain :as dom] '[eve.thread.net :as net] '[eve.thread.probe])
(let [[e d x] *command-line-args*
      cfg {:endpoint e :domain-id d :api-key (System/getenv "EVE_API_KEY")}
      dh (dom/attach! (net/rung cfg "eve.thread/cell")
                      {:rid (str "inspect-" (System/currentTimeMillis)) :ttl 60000 :requires '[eve.thread.probe]
                       :transports [{:rung :net :endpoint e :domain-id d}]})
      pool (dom/pool dh :work {:threads 0})
      ids (dom/submit-all! pool [['eve.thread.probe/who [(parse-long x)]]])
      [r] (dom/collect dh ids :in-order)]
  (println (pr-str {:state (:state r) :ran (get-in r [:value :ran]) :y (get-in r [:value :y])}))
  (flush)
  (dom/detach! dh)
  (System/exit 0))
"""


def log(msg):
    sys.stderr.write("vs inspect: %s\n" % msg)
    sys.stderr.flush()


def free_base(n):
    """a port p with p .. p+n-1 all free (the network takes consecutive ports)"""
    for _ in range(50):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            p = s.getsockname()[1]
        if p + n >= 65535:
            continue
        ok = True
        for q in range(p, p + n):
            with socket.socket() as s:
                try:
                    s.bind(("127.0.0.1", q))
                except OSError:
                    ok = False
                    break
        if ok:
            return p
    raise RuntimeError("no %d consecutive free ports" % n)


def _reader(proc):
    for line in proc.stdout:
        line = line.rstrip("\n")
        NET["log"].append(line)
        m = re.search(r"\(domain\s+(\S+?)\s*,\s*API key\s+(\S+?)\s*\)", line)
        if m:
            NET["domain"], NET["key"] = m.group(1), m.group(2)
        if line.startswith("{:step :ready"):
            r = {k: re.search(r':%s "([^"]+)"' % k, line).group(1) for k in ("broker", "store", "app")}
            r["threads"] = re.findall(r'"(http://[^"]+)"', re.search(r":threads \[([^\]]*)\]", line).group(1))
            r["pids"] = [int(x) for x in re.search(r":pids \[([^\]]*)\]", line).group(1).split()]
            r["hosts"] = re.findall(r'"([^"]+)"', re.search(r":hosts \[([^\]]*)\]", line).group(1))
            NET["ready"] = r


def start_network(stop):
    """bb net:local in a process group of its own; its ready line, or an error naming its last output"""
    if not shutil.which("bb"):
        sys.exit("vs inspect: babashka (bb) is not on PATH — the local network runs on it (https://babashka.org)")
    if not os.path.exists(os.path.join(EVE, "scripts", "net-local.clj")):
        sys.exit("vs inspect: eve's tree is absent (%s) — set VS_INSPECT_EVE to it" % EVE)
    port = free_base(2 + THREADS)
    proc = subprocess.Popen(["bb", "net:local", "--no-open", "--no-build", "--port", str(port), "--threads", str(THREADS)],
                            cwd=EVE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True)
    NET["proc"] = proc
    threading.Thread(target=_reader, args=(proc,), daemon=True).start()
    deadline = time.time() + 600
    while NET["ready"] is None or NET["key"] is None:
        if stop.is_set():
            raise KeyboardInterrupt
        if proc.poll() is not None:
            raise RuntimeError("the local network exited (rc %s):\n%s" % (proc.returncode, "\n".join(list(NET["log"])[-30:])))
        if time.time() > deadline:
            raise RuntimeError("the local network was not ready in 600 s:\n" + "\n".join(list(NET["log"])[-30:]))
        time.sleep(0.2)
    return NET["ready"]


def stop_network():
    proc = NET["proc"]
    if proc is None or proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGINT)        # net:local's shutdown hook stops its thread servers
        proc.wait(20)
    except (subprocess.TimeoutExpired, ProcessLookupError):
        pass
    try:
        os.killpg(proc.pid, signal.SIGKILL)       # whatever of the group is left
    except ProcessLookupError:
        pass
    proc.wait()


def health(url):
    try:
        with urllib.request.urlopen(url + "/health", timeout=1.5) as r:
            return json.loads(r.read().decode())
    except Exception:
        return None


def pid_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def node_state(nid):
    n = NODES[nid]
    pid = n.get("pid")
    h = health(n["url"].rstrip("/")) if n.get("probe") else None
    return {"id": nid, "name": n["name"], "kind": n["kind"], "url": n.get("url"), "pid": pid,
            "alive": pid_alive(pid) and (h is not None or not n.get("probe")),
            "uptime_s": round(time.time() - n["started"], 1), "program": n.get("program"), "health": h}


def topology():
    ids = ["server", "broker", "store"] + ["t%d" % i for i in range(THREADS)]
    nodes = [node_state(n) for n in ids]
    edges = [["browser", "server"], ["browser", "broker"], ["browser", "store"]]
    for i in range(THREADS):
        edges += [["t%d" % i, "broker"], ["t%d" % i, "store"]]
    return {"nodes": nodes, "domain": NET["domain"], "started": STARTED, "edges": edges}


def run_job(x):
    r = NET["ready"]
    t0 = time.time()
    try:
        p = subprocess.run(["bb", "-e", JOB_CLJ, r["broker"], NET["domain"], str(int(x))], cwd=EVE, capture_output=True,
                           text=True, timeout=120, env=dict(os.environ, EVE_API_KEY=NET["key"]))
        out = p.stdout.strip().split("\n")[-1] if p.stdout.strip() else ""
        m = re.search(r':ran "([^"]+)"', out)
        y = re.search(r":y (\d+)", out)
        st = re.search(r":state :(\S+?)[,} ]", out)
        ans = {"rc": p.returncode, "ran": m.group(1) if m else None, "y": int(y.group(1)) if y else None,
               "state": st.group(1) if st else None, "err": p.stderr[-2000:] if p.returncode else ""}
    except subprocess.TimeoutExpired:
        ans = {"rc": 124, "ran": None, "err": "timed out after 120 s"}
    ans["ms"] = int((time.time() - t0) * 1000)
    ans["x"] = int(x)
    return ans


def vs_bin():
    return os.environ.get("VS_BIN") or os.path.join(VSROOT, "bin", "vs")


class Handler(serve.Handler):
    config = {}

    def json_answer(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def own(self):
        """is this request from this server's own page: its Host the loopback address, a POST's Origin its own"""
        if self.headers.get("Host", "") not in self.hosts:
            return False
        o = self.headers.get("Origin")
        return o is None or o in self.origins

    def do_GET(self):
        route = self.path.split("?")[0]
        if route in ("/", "/index.html"):
            page = open(os.path.join(HERE, "page.html")).read().replace(
                "/*INSPECT-CONFIG*/", "window.__INSPECT__ = %s;" % json.dumps(self.config))
            body = page.encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if route.startswith("/api/"):
            if not self.own():
                return self.json_answer({"error": "not this server's page"}, 403)
            if route == "/api/topology":
                return self.json_answer(topology())
            if route == "/api/store":
                return self.json_answer({"health": health(NET["ready"]["store"]), "objects": [], "log": []})
            if route == "/api/broker-log":
                return self.json_answer({"lines": list(NET["log"])[-80:]})
            return self.json_answer({"error": "no such route"}, 404)
        super().do_GET()

    def do_POST(self):
        route = self.path.split("?")[0]
        if route not in ("/api/eval", "/api/job"):
            return super().do_POST() if hasattr(super(), "do_POST") else self.json_answer({"error": "no such route"}, 404)
        if not self.own():
            return self.json_answer({"error": "not this server's page"}, 403)
        n = int(self.headers.get("Content-Length", "0") or 0)
        try:
            req = json.loads(self.rfile.read(n) or b"{}")
        except ValueError:
            return self.json_answer({"error": "not JSON"}, 400)
        if route == "/api/job":
            try:
                return self.json_answer(run_job(int(req.get("x", 7))))
            except (TypeError, ValueError):
                return self.json_answer({"error": "x is not an integer"}, 400)
        code = req.get("code", "")
        t0 = time.time()
        try:
            r = subprocess.run([vs_bin(), "-e", code], cwd=VSROOT, capture_output=True, text=True, timeout=120)
            ans = {"rc": r.returncode, "out": r.stdout[-8000:], "err": r.stderr[-4000:]}
        except subprocess.TimeoutExpired:
            ans = {"rc": 124, "out": "", "err": "timed out after 120 s"}
        ans["ms"] = int((time.time() - t0) * 1000)
        self.json_answer(ans)


def main():
    args, want_open = [], False
    for a in sys.argv[1:]:
        if a == "--open":
            want_open = True
        else:
            args.append(a)
    if not 1 <= len(args) <= 2:
        sys.exit("usage: launch.py <dashboard.wasm> [port] [--open]")
    stop = threading.Event()
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: stop.set())
    try:
        log("starting eve's local network (bb net:local) ...")
        r = start_network(stop)
        now = time.time()
        bb = NET["proc"].pid
        NODES["broker"] = {"name": "atom broker", "kind": "broker", "url": r["broker"], "pid": bb, "started": now,
                           "probe": True, "program": "eve.net.broker (bb net:local)"}
        NODES["store"] = {"name": "blob store", "kind": "store", "url": r["store"], "pid": bb, "started": now,
                          "probe": True, "program": "eve.net.store (bb net:local)"}
        for i, u in enumerate(r["threads"]):
            NODES["t%d" % i] = {"name": "thread server %d" % i + (" · app host" if i == 0 else ""), "kind": "thread",
                                "url": u, "pid": r["pids"][i], "started": now, "probe": True,
                                "program": "eve.thread.server (%s)" % (r["hosts"][i] if i < len(r["hosts"]) else "bb")}
        serve.Handler.program = os.path.realpath(args[0])
        httpd = serve.http.server.ThreadingHTTPServer(
            ("127.0.0.1", int(args[1]) if len(args) > 1 else 0),
            serve.functools.partial(Handler, directory=serve.HERE))
        port = httpd.server_address[1]
        Handler.hosts = ("127.0.0.1:%d" % port, "localhost:%d" % port)
        Handler.origins = tuple("http://" + h for h in Handler.hosts)
        Handler.config = {"broker": r["broker"], "store": r["store"], "apiKey": NET["key"], "domain": NET["domain"],
                          "server": "http://127.0.0.1:%d" % port, "threads": r["threads"], "app": r["app"]}
        NODES["server"] = {"name": "dashboard server", "kind": "server", "url": "http://127.0.0.1:%d/" % port,
                           "pid": os.getpid(), "started": STARTED, "program": "vs/inspect/launch.py"}
        url = "http://127.0.0.1:%d/" % port
        print("vs inspect: %s  (broker %s, store %s, thread servers %s)" % (url, r["broker"], r["store"],
                                                                           " ".join(r["threads"])), flush=True)
        threading.Thread(target=httpd.serve_forever, daemon=True).start()
        if want_open:
            serve.open_page(url)
        while not stop.wait(1.0):
            if NET["proc"].poll() is not None:
                log("the local network exited (rc %s)" % NET["proc"].returncode)
                break
        httpd.shutdown()
        httpd.server_close()      # the port closes first: nothing answers while the nodes stop
    except KeyboardInterrupt:
        log("stopped while the network started")
    finally:
        stop_network()


if __name__ == "__main__":
    main()
