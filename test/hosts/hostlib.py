"""hostlib — the shared parts of the host acceptance drivers (vs/test-hosts/<host>/*_test.py).

A driver counts checks and prints `HOST-TEST: <host> checks=N pass=P fail=F`, exiting 0 only at F = 0 and N > 0
(the L18 plan §2). The programs under test are `.vs` under <host>/progs/.
"""
import faulthandler
import os
import signal
import subprocess
import sys
import threading
import time

faulthandler.register(signal.SIGUSR1)   # kill -USR1 <pid> prints where a driver is stuck
HERE = os.path.dirname(os.path.realpath(__file__))
VSROOT = os.path.dirname(os.path.dirname(HERE))
VS_TERM = os.path.join(VSROOT, "src", "term", "hosts", "wasmtime", "vs-term")


class Checks:
    def __init__(self, host):
        self.host, self.n, self.fail, self.skipped = host, 0, 0, 0

    def check(self, name, ok, detail=""):
        self.n += 1
        if not ok:
            self.fail += 1
        sys.stdout.write("  %s  %s%s\n" % ("PASS" if ok else "FAIL", name, "" if ok or not detail else "  -- " + str(detail)[:400]))
        sys.stdout.flush()

    def skip(self, name, count, why):
        """checks that were NOT run, said out loud: a SKIP line, and `skipped=` on the tally (a skip is never silent)"""
        self.skipped += count
        sys.stdout.write("  SKIP  %s  (%d check%s not run: %s)\n" % (name, count, "" if count == 1 else "s", why))
        sys.stdout.flush()

    def done(self):
        sys.stdout.write("HOST-TEST: %s checks=%d pass=%d fail=%d%s\n" % (self.host, self.n, self.n - self.fail, self.fail,
                                                                     " skipped=%d" % self.skipped if self.skipped else ""))
        sys.stdout.flush()
        sys.exit(0 if self.fail == 0 and self.n > 0 else 1)


STRING_LEAF_CID = bytes.fromhex("329d9c9b9a999897aaaaaaaaaaaaaaaa")


def value_blob(data):
    """a byte string's wire form as a VALUE blob (vs.base.net.walk/string-blob; eve's doc/network-atoms/WIRE.md §7): the
    kernel's canonical STRING_LEAF bytes [CID 16][len u32 LE][0 u32][bytes] — what the kernel adopts, under its SHA-256"""
    import struct
    return STRING_LEAF_CID + struct.pack("<II", len(data), 0) + data


def progs(host):
    """the programs of a host's driver; `shared` holds the ones several hosts run unchanged"""
    return os.path.join(HERE, host, "progs") if host != "shared" else os.path.join(HERE, "progs")


def _build_hash(files):
    """the hex digest of `files` (each named and hashed), the sources a program can reach — every library root the
    launcher resolves a namespace from: src/ (vs.*, cljs-thread, clojure.*, java.*, …) and vendor/ (eve, reagami, …) —
    and the builder — the one `vs` compiles with: VALUESCRIPT_PATH when set, else the committed valuescript.wasm (the
    round-2 audit's nit: a VALUESCRIPT_PATH compile could be served the committed builder's result). MEASURED before
    (2026-12-05): the hash read src/vs's .vs alone, so an edit of vendor/eve's eve.dom was served the compile cached
    before it. The records the compile is served from (records/, every file) and the records writer's sources
    (src/vs/toolchain) are in it too. MEASURED before (2026-12-21): the walk pruned every directory named toolchain and
    never read records/, so a re-minted eve.host record (c8a0447a8f8) was served page_tier-c800a70dba735db6.wasm, compiled
    before it, and fetch_on_miss read 0/6 on wasmtime"""
    import hashlib
    h = hashlib.sha256()
    files = list(files)
    keep = os.path.join(VSROOT, "src", "vs", "toolchain")
    for top in ("src", "vendor"):
        for root, dirs, fs in os.walk(os.path.join(VSROOT, top)):
            dirs[:] = sorted(d for d in dirs if d not in ("kernel", "toolchain", "engine", "node_modules")
                             or os.path.join(root, d) == keep)
            files += [os.path.join(root, f) for f in sorted(fs) if f.endswith((".vs", ".cljc", ".cljs", ".clj"))]
    for root, dirs, fs in os.walk(os.path.join(VSROOT, "records")):
        dirs.sort()
        files += [os.path.join(root, f) for f in sorted(fs)]
    files.append(os.environ.get("VALUESCRIPT_PATH") or os.path.join(VSROOT, "src", "vs", "kernel", "wasm", "valuescript.wasm"))
    for f in files:
        h.update(f.encode() + b"\0" + hashlib.sha256(open(f, "rb").read()).digest())
    return h.hexdigest()


def _cache_dir():
    cache = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "vs-hosts")
    os.makedirs(cache, exist_ok=True)
    return cache


def compile_vs(src):
    """a .vs program -> its linked .wasm (vs compile), cached by the content of the program, the vs.* sources it can
    reach under src/vs and the builder (_build_hash)"""
    vs = os.path.join(VSROOT, "bin", "vs")
    out = os.path.join(_cache_dir(), "%s-%s.wasm" % (os.path.splitext(os.path.basename(src))[0], _build_hash([src])[:16]))
    if not os.path.exists(out):
        r = subprocess.run([vs, "compile", src, "-o", out], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if r.returncode != 0 or not os.path.exists(out):
            raise RuntimeError("vs compile %s failed (rc %d): %s" % (src, r.returncode, (r.stdout + r.stderr).decode("utf-8", "replace")[-600:]))
    return out


class Proc:
    """a child process whose stdout lines are collected by a thread (so a test can wait for a line)"""

    def __init__(self, cmd, env=None, cwd=None):
        e = dict(os.environ)
        e.update(env or {})
        self.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=e, cwd=cwd)
        self.lines, self.err = [], bytearray()
        self.cv = threading.Condition()
        threading.Thread(target=self._read_out, daemon=True).start()
        threading.Thread(target=self._read_err, daemon=True).start()

    def _read_out(self):
        for raw in self.p.stdout:
            with self.cv:
                self.lines.append(raw.decode("utf-8", "replace").rstrip("\n"))
                self.cv.notify_all()
        with self.cv:
            self.lines.append(None)
            self.cv.notify_all()

    def _read_err(self):
        for raw in self.p.stderr:
            self.err += raw

    def wait_line(self, timeout=240.0, n=0):
        """the n-th (0-based) stdout line, waiting up to timeout seconds; None on timeout or end of output"""
        end = time.monotonic() + timeout
        with self.cv:
            while len(self.lines) <= n:
                if self.lines and self.lines[-1] is None:
                    return None   # the output ended before line n: no later line comes (each wait was its full timeout)
                left = end - time.monotonic()
                if left <= 0:
                    return None
                self.cv.wait(left)
            return self.lines[n]

    def stop(self):
        if self.p.poll() is None:
            self.p.terminate()
            try:
                self.p.wait(10)
            except subprocess.TimeoutExpired:
                self.p.kill()
                self.p.wait()
        return self.p.returncode

    def stderr_text(self):
        return self.err.decode("utf-8", "replace")


# ── workerd (Cloudflare's runtime, run locally) ─────────────────────────────────────────────────────────────────────
WORKERD_VERSION = "1.20261012.1"


def workerd_bin():
    """the workerd binary of the npm package workerd@1.20261012.1, installed once into ~/.cache/vs-hosts/workerd"""
    d = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "vs-hosts", "workerd")
    b = os.path.join(d, "node_modules", ".bin", "workerd")
    if not os.path.exists(b):
        os.makedirs(d, exist_ok=True)
        subprocess.run(["npm", "init", "-y"], cwd=d, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        subprocess.run(["npm", "install", "workerd@" + WORKERD_VERSION, "--no-audit", "--no-fund"], cwd=d,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    return b


def free_port():
    import socket
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def build_cf(entry, out, args=(), env=None, cwd=None):
    """vs/scripts/build-cf-worker over a .vs entry into directory `out` (`env` / `cwd` for the compile: a program
    whose :require-wasm reads a kernel module from the directory it compiles in)"""
    cmd = [os.path.join(VSROOT, "scripts", "build-cf-worker")] + list(args) + [entry, out]
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env, cwd=cwd)
    if r.returncode != 0:
        raise RuntimeError("build-cf-worker failed: " + (r.stdout + r.stderr).decode("utf-8", "replace")[-600:])


def build_cf_cached(entry):
    """build_cf over a .vs entry with no requires outside src/vs, once per content: the bundle's directory under the
    cache, keyed by the entry, the vs.* sources, the builder, the host wrappers (vs/hosts/cloudflare/) and
    build-cf-worker itself. Copy its files into a run directory; never run workerd in it."""
    import glob
    import shutil
    wrappers = sorted(glob.glob(os.path.join(VSROOT, "src", "hosts", "cloudflare", "*.mjs")))
    key = _build_hash([entry, os.path.join(VSROOT, "scripts", "build-cf-worker")] + wrappers)[:16]
    out = os.path.join(_cache_dir(), "cf-%s-%s" % (os.path.splitext(os.path.basename(entry))[0], key))
    if not os.path.exists(os.path.join(out, "program.wasm")):
        tmp = out + ".building-%d" % os.getpid()
        shutil.rmtree(tmp, ignore_errors=True)
        build_cf(entry, tmp)
        try:
            os.rename(tmp, out)
        except OSError:                      # another process built it first: theirs is the same content
            shutil.rmtree(tmp, ignore_errors=True)
    return out


COMPAT_FLAGS = '["no_handle_cross_request_promise_resolution"]'   # the program\'s suspended continuation is resumed by a later request


def capnp(out, port, do=False, extra_services="", extra_bindings="", main_name="worker.mjs", outbound=False, do_class="ProgramDO", do_binding="PROGRAM_DO", debug=True, sql=True, outbound_addr=None):
    """a workerd config.capnp for the bundle in `out`: one Worker `main` on 127.0.0.1:<port>; with `do`, a SQLite-backed
    Durable Object class ProgramDO with on-disk storage under <out>/do-data; with `outbound`, the Worker may fetch
    loopback addresses; with `outbound_addr` ("127.0.0.1:port"), EVERY outbound fetch goes to that plain-HTTP stand-in whatever
    host and scheme it names (a Worker that fetches fixed public hosts, tested without the network). extra_* splice more services / bindings (capnp text). `sql` is whether the class is SQLite-backed (enableSql: what a wrangler.toml's `new_sqlite_classes` declares; apps_test
    reads it from the app's own toml); `debug` binds VS_HOST_DEBUG=1: the wrapper then
    adds the `x-instantiations` / `x-memory-bytes` response headers the drivers read (off in a deployed Worker)."""
    mods = ('(name = "%s", esModule = embed "%s"), (name = "wasi.mjs", esModule = embed "wasi.mjs"), '
            '(name = "program.wasm", wasm = embed "program.wasm")' % (main_name, main_name))
    if main_name != "do.mjs" and os.path.exists(os.path.join(out, "do.mjs")):
        mods += ', (name = "do.mjs", esModule = embed "do.mjs")'
    dobits = ""
    if debug:
        extra_bindings += '(name = "VS_HOST_DEBUG", text = "1"),'
    if do:
        dobits = ('durableObjectNamespaces = [(className = "%s", uniqueKey = "vs-program-do", enableSql = %s)],\n'
                  '  durableObjectStorage = (localDisk = "do-disk"),\n' % (do_class, "true" if sql else "false"))
        extra_bindings += '(name = "%s", durableObjectNamespace = "%s"),' % (do_binding, do_class)
        extra_services += '(name = "do-disk", disk = (path = "do-data", writable = true)),'
        os.makedirs(os.path.join(out, "do-data"), exist_ok=True)
    if outbound_addr:
        extra_services += '(name = "internet", external = (address = "%s", http = ())),' % outbound_addr
        dobits += '  globalOutbound = "internet",\n'
    elif outbound:
        extra_services += '(name = "internet", network = (allow = ["public", "private", "local"])),'
        dobits += '  globalOutbound = "internet",\n'
    text = '''using Workerd = import "/workerd/workerd.capnp";
const config :Workerd.Config = (
  services = [ (name = "main", worker = .mainWorker), %s ],
  sockets = [ (name = "http", address = "127.0.0.1:%d", http = (), service = "main") ]
);
const mainWorker :Workerd.Worker = (
  modules = [ %s ],
  compatibilityDate = "2026-10-01",
  compatibilityFlags = %s,
  %s
  bindings = [ %s ],
);
''' % (extra_services, port, mods, COMPAT_FLAGS, dobits, extra_bindings)
    path = os.path.join(out, "config.capnp")
    open(path, "w").write(text)
    return path


class Workerd(Proc):
    """workerd serving a config; wait_ready() polls the port"""

    def __init__(self, config, port, cwd):
        super().__init__([workerd_bin(), "serve", "--experimental", config], cwd=cwd)
        self.port = port

    def wait_ready(self, timeout=60):
        import socket
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if self.p.poll() is not None:
                return False
            try:
                socket.create_connection(("127.0.0.1", self.port), timeout=1).close()
                return True
            except OSError:
                time.sleep(0.2)
        return False


def http_bytes(port, path, method="GET", body=None, headers=None, timeout=60):
    """one HTTP request to 127.0.0.1:<port>: (status, headers dict lower-cased, body BYTES)"""
    import http.client
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
    c.request(method, path, body=body, headers=headers or {})
    r = c.getresponse()
    data = r.read()
    h = {k.lower(): v for k, v in r.getheaders()}
    c.close()
    return r.status, h, data


def http(port, path, method="GET", body=None, headers=None, timeout=60):
    """one HTTP request to 127.0.0.1:<port>: (status, headers dict lower-cased, body text)"""
    import http.client
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
    c.request(method, path, body=body, headers=headers or {})
    r = c.getresponse()
    data = r.read().decode("utf-8", "replace")
    h = {k.lower(): v for k, v in r.getheaders()}
    c.close()
    return r.status, h, data


class WsClient:
    """a minimal RFC 6455 client (python3 standard library only) on 127.0.0.1:<port><path>: the upgrade, text frames out
    (masked, as a client's must be) and in. status is the upgrade's HTTP status (101 when accepted); recv(timeout) is the
    next text message, None on a timeout or a close (closed then holds the close code)"""

    def __init__(self, port, path, timeout=30):
        import base64
        import socket
        self.s = socket.create_connection(("127.0.0.1", port), timeout=timeout)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall(("GET %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                        "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n" % (path, port, key)).encode())
        head = b""
        while b"\r\n\r\n" not in head:
            c = self.s.recv(4096)
            if not c:
                break
            head += c
        head, _, self.buf = head.partition(b"\r\n\r\n")
        line = head.split(b"\r\n", 1)[0].decode("latin-1")
        self.status = int(line.split()[1]) if len(line.split()) > 1 else 0
        self.closed = None

    def send(self, text, op=1):
        import struct
        p = text.encode("utf-8") if isinstance(text, str) else text
        mask = os.urandom(4)
        n = len(p)
        h = bytes([0x80 | op]) + (bytes([0x80 | n]) if n < 126 else bytes([0x80 | 126]) + struct.pack("!H", n) if n < 65536
                                  else bytes([0x80 | 127]) + struct.pack("!Q", n))
        self.s.sendall(h + mask + bytes(b ^ mask[i & 3] for i, b in enumerate(p)))

    def _need(self, n, end):
        import socket
        while len(self.buf) < n:
            left = end - time.monotonic()
            if left <= 0:
                return False
            self.s.settimeout(left)
            try:
                c = self.s.recv(65536)
            except socket.timeout:
                return False
            if not c:
                return False
            self.buf += c
        return True

    def recv(self, timeout=10):
        import struct
        end = time.monotonic() + timeout
        while True:
            if not self._need(2, end):
                return None
            op, n, o = self.buf[0] & 15, self.buf[1] & 127, 2
            if n == 126:
                if not self._need(4, end):
                    return None
                n, o = struct.unpack("!H", self.buf[2:4])[0], 4
            elif n == 127:
                if not self._need(10, end):
                    return None
                n, o = struct.unpack("!Q", self.buf[2:10])[0], 10
            if not self._need(o + n, end):
                return None
            p, self.buf = self.buf[o:o + n], self.buf[o + n:]
            if op == 8:
                self.closed = struct.unpack("!H", p[:2])[0] if len(p) >= 2 else 1005
                return None
            if op == 9:
                self.send(p, op=10)
                continue
            if op in (1, 2):
                return p.decode("utf-8", "replace")

    def close(self, code=1000):
        import struct
        try:
            self.send(struct.pack("!H", code), op=8)
            self.s.close()
        except OSError:
            pass
