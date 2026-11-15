"""vs_blobstore — the drivers' handle on the sim's blob store: the VS program vs/test-hosts/workerd/progs/blob_store.vs
in its own workerd process, its blobs files on disk through workerd's writable disk service.
Test tooling: it starts the store and reads it for the rows; the store's
answers are the program's.

It keeps the interface the blob-io drivers were written against (the retired in-process stand-in's), so a driver
imports it as `blobstore`:
  start() -> (server, port)   the program built once per content (hostlib.build_cf_cached), a run directory made, the
                              config written (hostlib.capnp: the disk service `blobs` bound as BLOBS, STORE_BUCKET),
                              workerd started and serving; server.shutdown() stops it and removes the directory
  Store.objects               {"<bucket>/<key>": bytes} over the files under <run>/blobs/ — reading reads the file;
                              assigning WRITES the file (a tamper row corrupts the disk, which is what a corrupted store
                              is); del removes it
  Store.log                   the store's request log, read from GET /_log at each use: (method, path, query dict);
                              .clear() posts /_log/clear
  Store.bucket                "bkt"
"""
import collections.abc
import os
import shutil
import tempfile
import urllib.parse

import hostlib

PROG = os.path.join(hostlib.HERE, "workerd", "progs", "blob_store.vs")
BUNDLE = ("program.wasm", "wasi.mjs", "worker.mjs", "do.mjs")
_current = None   # the Server start() last started: what Store reads


class Server:
    """one store: a run directory and the workerd serving it on 127.0.0.1:<port>"""

    def __init__(self, run_dir=None, port=None):
        self.owned = run_dir is None
        self.dir = run_dir or tempfile.mkdtemp(prefix="vs-blob-store-")
        self.port = port or hostlib.free_port()
        self.w = None

    def start(self):
        """the bundle copied in (unless present), the config written, workerd started; True once it is serving"""
        bundle = hostlib.build_cf_cached(PROG)
        for f in BUNDLE:
            if not os.path.exists(os.path.join(self.dir, f)):
                shutil.copy(os.path.join(bundle, f), os.path.join(self.dir, f))
        os.makedirs(os.path.join(self.dir, "blobs"), exist_ok=True)
        cfg = hostlib.capnp(self.dir, self.port,
                            extra_services='(name = "blobs", disk = (path = "blobs", writable = true)),',
                            extra_bindings='(name = "BLOBS", service = "blobs"), (name = "STORE_BUCKET", text = "%s"),' % Store.bucket)
        self.w = hostlib.Workerd(cfg, self.port, self.dir)
        if not self.w.wait_ready():
            raise RuntimeError("the blob store's workerd did not start: " + self.w.stderr_text()[-600:])
        return True

    def stop(self):
        """workerd stopped; the run directory (the blobs) kept"""
        if self.w:
            self.w.stop()
            self.w = None

    def shutdown(self):
        self.stop()
        if self.owned:
            shutil.rmtree(self.dir, ignore_errors=True)

    def stderr_text(self):
        return self.w.stderr_text() if self.w else ""

    @property
    def blobs(self):
        return os.path.join(self.dir, "blobs")


def start(run_dir=None, port=None):
    """-> (server, port): the store serving; server.shutdown() stops it"""
    global _current
    s = Server(run_dir, port)
    s.start()
    _current = s
    return s, s.port


def _server():
    if _current is None:
        raise RuntimeError("vs_blobstore: start() first")
    return _current


class _Objects(collections.abc.MutableMapping):
    """{"<bucket>/<key>": bytes} over the files <run>/blobs/<bucket>/<key>"""

    def _path(self, k):
        b, sep, key = k.partition("/")
        if not sep or not b or not key or "/" in key or key in (".", "..") or b in (".", ".."):
            raise KeyError(k)
        return os.path.join(_server().blobs, b, key)

    def __getitem__(self, k):
        try:
            with open(self._path(k), "rb") as f:
                return f.read()
        except (FileNotFoundError, IsADirectoryError):
            raise KeyError(k)

    def __setitem__(self, k, v):
        p = self._path(k)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "wb") as f:
            f.write(bytes(v))

    def __delitem__(self, k):
        try:
            os.remove(self._path(k))
        except FileNotFoundError:
            raise KeyError(k)

    def __contains__(self, k):
        try:
            return os.path.isfile(self._path(k))
        except KeyError:
            return False

    def __iter__(self):
        root = _server().blobs
        for b in sorted(os.listdir(root)):
            if os.path.isdir(os.path.join(root, b)):
                for key in sorted(os.listdir(os.path.join(root, b))):
                    if os.path.isfile(os.path.join(root, b, key)):
                        yield b + "/" + key

    def __len__(self):
        return sum(1 for _ in self)


class _Log(collections.abc.Sequence):
    """the store's request log, read at each use: [(method, path, query dict)]"""

    def _lines(self):
        st, _, text = hostlib.http(_server().port, "/_log")
        if st != 200:
            raise RuntimeError("GET /_log -> %d" % st)
        out = []
        for line in text.split("\n"):
            if line:
                m, p, q = (line.split("\t") + ["", ""])[:3]
                out.append((m, p, urllib.parse.parse_qs(q)))
        return out

    def __getitem__(self, i):
        return self._lines()[i]

    def __len__(self):
        return len(self._lines())

    def __iter__(self):
        return iter(self._lines())

    def clear(self):
        st, _, _ = hostlib.http(_server().port, "/_log/clear", "POST", b"")
        if st != 204:
            raise RuntimeError("POST /_log/clear -> %d" % st)

    def __repr__(self):
        return repr(self._lines())


class Store:
    objects = _Objects()
    log = _Log()
    bucket = "bkt"
