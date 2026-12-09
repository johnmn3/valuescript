"""a local HTTP fixture for the fetch drivers: GET /hello -> 200 "fixture body" + X-Fixture; GET /bytes256 -> the 256 byte
values; GET /blob/<n> -> n bytes; POST /echo echoes the body; anything else 404"""
import http.server
import socket
import threading

# Every stand-in speaks HTTP/1.1 with a Content-Length on each reply (a kept-alive connection), as the real services
# workerd talks to do. BaseHTTPRequestHandler's default is HTTP/1.0, which closes the connection right after each reply;
# under load workerd then answered a program's KV put with "Network connection lost." although the stand-in had stored the
# value and replied (L18 r2 M2: async_test 3 failures in 18 runs against that default under 6 CPU burners, 0 in 20 with
# HTTP/1.1; vs/test-hosts/README.md).
PROTOCOL = "HTTP/1.1"


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = PROTOCOL

    def log_message(self, *a):
        pass

    def reply(self, status, body, extra=None):
        data = body if isinstance(body, bytes) else body.encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(data)))
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/hello":
            self.reply(200, "fixture body", {"X-Fixture": "yes"})
        elif self.path == "/bytes256":                       # every byte value once (vs.host fetch :as :bytes)
            self.reply(200, bytes(range(256)))
        elif self.path.startswith("/blob/"):                 # /blob/<n>: n bytes, each its index mod 251 (the bench's bodies)
            n = int(self.path[6:])
            self.reply(200, bytes(i % 251 for i in range(n)))
        else:
            self.reply(404, "not here")

    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(n)
        if self.path == "/echo":
            self.reply(200, body)
        else:
            self.reply(404, "not here")


def start():
    """-> (server, port): serving on a thread; server.shutdown() stops it"""
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, srv.server_address[1]


def refused_port():
    """a port with no listener"""
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class KvHandler(http.server.BaseHTTPRequestHandler):
    """a local stand-in for the service behind a workerd `kvNamespace` binding: workerd's KV client speaks
    GET/PUT/DELETE /<url-encoded key> and GET /?prefix=… (a JSON list); `store` is the dict; `log` the requests seen"""
    protocol_version = PROTOCOL
    store = {}
    log = []

    def log_message(self, *a):
        pass

    def _key(self):
        import urllib.parse
        u = urllib.parse.urlsplit(self.path)
        return urllib.parse.unquote(u.path.lstrip("/")), urllib.parse.parse_qs(u.query)

    def _send(self, status, body=b"", ctype="application/octet-stream"):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        k, q = self._key()
        self.log.append(("GET", self.path))
        if k == "":
            import json
            prefix = (q.get("prefix") or [""])[0]
            keys = sorted(x for x in self.store if x.startswith(prefix))
            self._send(200, json.dumps({"keys": [{"name": x} for x in keys], "list_complete": True, "cacheStatus": None}).encode(),
                       "application/json")
        elif k in self.store:
            self._send(200, self.store[k])
        else:
            self._send(404, b'{"error":"not found"}', "application/json")

    def do_PUT(self):
        k, _ = self._key()
        self.log.append(("PUT", self.path))
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            body = b""
            while True:
                n = int(self.rfile.readline().strip() or b"0", 16)
                if n == 0:
                    self.rfile.readline()
                    break
                body += self.rfile.read(n)
                self.rfile.readline()
        else:
            body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        self.store[k] = body
        self._send(200, b"OK", "text/plain")

    def do_DELETE(self):
        k, _ = self._key()
        self.log.append(("DELETE", self.path))
        self.store.pop(k, None)
        self._send(200, b"OK", "text/plain")


def start_kv():
    """-> (server, port, store): a KV-protocol service on a thread"""
    KvHandler.store = {}
    KvHandler.log = []
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), KvHandler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, srv.server_address[1], KvHandler


def start_files(files, log=None):
    """-> (server, port): a static file service (the ASSETS binding's stand-in): `files` maps a path to (content-type,
    bytes); any other path is a 404. `log` collects (method, path) of the requests seen."""
    class H(http.server.BaseHTTPRequestHandler):
        protocol_version = PROTOCOL

        def log_message(self, *a):
            pass

        def _do(self):
            if log is not None:
                log.append((self.command, self.path))
            path = self.path.split("?", 1)[0]
            if path in files:
                ctype, body = files[path]
                self.send_response(200)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body if self.command != "HEAD" else b"")
            else:
                self.send_response(404)
                self.send_header("Content-Length", "9")
                self.end_headers()
                self.wfile.write(b"not found")
        do_GET = do_HEAD = _do
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, srv.server_address[1]


def start_upstream(seen):
    """-> (server, port): a stand-in for the mirror coordinator (MIRROR_ENDPOINT): answers every GET with a JSON body
    naming the path and the Authorization header it saw; `seen` collects (method, path, headers dict)"""
    import json

    class H(http.server.BaseHTTPRequestHandler):
        protocol_version = PROTOCOL

        def log_message(self, *a):
            pass

        def _do(self):
            n = int(self.headers.get("Content-Length", "0"))
            body = self.rfile.read(n) if n else b""
            seen.append((self.command, self.path, dict(self.headers), body))
            out = json.dumps({"status": "ok", "path": self.path, "authorization": self.headers.get("Authorization"),
                              "echo": body.decode("utf-8", "replace")}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(out)))
            self.send_header("Authorization", "must-be-stripped")
            self.end_headers()
            self.wfile.write(out)
        do_GET = do_POST = _do
    class Quiet(http.server.ThreadingHTTPServer):
        def handle_error(self, request, client_address):      # a client that drops a kept-alive connection is not news
            import sys
            if not isinstance(sys.exc_info()[1], (ConnectionResetError, BrokenPipeError)):
                super().handle_error(request, client_address)
    srv = Quiet(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, srv.server_address[1]
