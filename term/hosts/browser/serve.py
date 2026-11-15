#!/usr/bin/env python3
"""serve.py — serves the browser host with the cross-origin isolation a SharedArrayBuffer and the program's shared
memory need (Cross-Origin-Opener-Policy: same-origin, Cross-Origin-Embedder-Policy: require-corp).

    python3 vs/term/hosts/browser/serve.py <program.wasm> [port] [--file PATH | --project FILE [--css CSS] | --page FILE] [--open]
    # then open the URL it prints

The page's files are this directory's; /program.wasm is the program given; port 0 is any free port.

--file PATH is `vs edit --browser`'s file edge (vs/term/SCOPE-DECISIONS.md, decision 7). GET /file answers PATH's
bytes (404 while it does not exist) with an X-Veil-File header naming it (percent-encoded), so the worker preopens it
as the one file of `/` and passes its name as the program's argument; PUT /file writes the request's body to PATH —
the editor's save. Nothing else is written, nothing else is read this way, and /file answers only a request whose
Host is this server's own loopback address (a page elsewhere cannot reach it by DNS rebinding, and PUT is not a
simple request: another origin cannot send one without a CORS preflight, which this server never grants). Without
--file, /file is 404 with no header and the worker preopens nothing, as before.
--page FILE answers / with FILE instead of this directory's index.html: an app's own page over the same host files
(dom.js, worker.js) and /program.wasm — vs/ex/reagami_counter's page, which loads the libraries its program reaches.
--open opens the page in the desktop's browser (xdg-open / open) when there is a display to show it.

--project FILE [--css CSS] is the Veil page's file edge (`vs edit --dom`; CLJSJ Phase 5, docs/cljs-compat/design.md
§9: veil/src/veil/app.vs run in the vs.dom page; vs/term/SCOPE-DECISIONS.md, decision 9): FILE's directory is the project,
and / answers the page (dom.html). GET /api/init answers {file, content, root, fileTree} — FILE's path in the project,
its text ("" while FILE does not exist: the first save creates it), the project's name, and the project's files and
directories (two levels, dot names skipped); POST /api/open {path} answers {ok, path, text} of a file in the project;
POST /api/save {path, text} writes one ({ok}). A path that leaves the project is refused (ok false). The text is the
file's UTF-8 with its line ends as LF; a file whose first line ends in CR LF is saved with CR LF again, and a file that
is not UTF-8 text is never written (open answers ok false; FILE itself opens empty, its save refused), so no save
rewrites what the page did not show. GET /app.css answers CSS. Like /file, these answer only a request whose Host is
this server's loopback address; a POST must also be `Content-Type: application/json` (415 otherwise: another origin
cannot send that type without a CORS preflight, which this server never grants) and, when the browser names an Origin,
come from this server's own (403 otherwise). Without --project they are 404 and / is the terminal page, as before.

Python 3 standard library only."""
import functools, http.server, json, os, subprocess, sys, urllib.parse

HERE = os.path.dirname(os.path.realpath(__file__))


class Handler(http.server.SimpleHTTPRequestHandler):
    program = None
    file = None       # --file: the one file /file reads and writes
    project = None    # --project: the Veil page's project file (its directory is the project)
    css = None        # --css: the stylesheet /app.css answers
    page = None       # --page: the HTML file / answers
    hosts = ()        # the Host values /file and /api answer
    origins = ()      # the Origin values a POST /api may name: this server's own
    crlf = set()      # project files read with CR LF line ends: saved with them again
    undecodable = set()   # project files that are not UTF-8 text: never saved

    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def answer(self, code, body=b"", named=False):
        self.send_response(code)
        if named:
            self.send_header("X-Veil-File", urllib.parse.quote(os.path.basename(self.file)))
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def file_request(self):
        """may this request use /file? Anything else is answered here (404, 403) and is False"""
        if self.path.split("?")[0] != "/file" or self.file is None:
            self.answer(404)
            return False
        if self.headers.get("Host", "") not in self.hosts:
            self.answer(403)
            return False
        return True

    # ── the Veil page's project edge (--project) ──────────────────────────────────────────────────────────────────
    def api_request(self):
        """may this request use /api? Anything else is answered here (404, 403) and is False"""
        if self.project is None:
            self.answer(404)
            return False
        if self.headers.get("Host", "") not in self.hosts:
            self.answer(403)
            return False
        return True

    def api_post(self):
        """may this POST /api write? Only one this page could have sent: JSON (a cross-origin page cannot send that
        type without a CORS preflight, never granted here; a form or a no-cors fetch cannot send it at all) from this
        server's own origin when the browser names one. Anything else is answered here (415, 403) and is False"""
        if self.headers.get("Content-Type", "").split(";")[0].strip().lower() != "application/json":
            self.answer(415)
            return False
        origin = self.headers.get("Origin")
        if origin is not None and origin not in self.origins:
            self.answer(403)
            return False
        return True

    def read_text(self, p):
        """project file p's text for the page — UTF-8, its line ends as LF (the page's model) — or None when p is not
        UTF-8 text (the page would save its undecodable bytes as U+FFFD, so such a file is never written). A file whose
        first line ends in CR LF is remembered and saved with CR LF again (veil.term-editor's rule)."""
        with open(p, "rb") as f:
            raw = f.read()
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            self.undecodable.add(p)
            return None
        self.undecodable.discard(p)
        nl = text.find("\n")
        if nl > 0 and text[nl - 1] == "\r":
            self.crlf.add(p)
        else:
            self.crlf.discard(p)
        return text.replace("\r\n", "\n").replace("\r", "\n")

    def write_text(self, p, text):
        """the page's text into project file p: CR LF line ends when p was read with them"""
        if p in self.crlf:
            text = text.replace("\r\n", "\n").replace("\n", "\r\n")
        with open(p, "w", encoding="utf-8", newline="") as f:
            f.write(text)

    def json_answer(self, obj):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def in_project(self, rel):
        """the real path of project-relative `rel`, or None when it leaves the project"""
        root = os.path.dirname(self.project)
        p = os.path.realpath(os.path.join(root, rel))
        return p if p == root or p.startswith(root + os.sep) else None

    def tree(self, d, depth):
        root = os.path.dirname(self.project)
        out = []
        for name in sorted(os.listdir(d)):
            if name.startswith("."):
                continue
            p = os.path.join(d, name)
            rel = os.path.relpath(p, root)
            if os.path.isdir(p):
                out.append({"name": name, "path": rel, "type": "dir",
                            "children": self.tree(p, depth - 1) if depth > 1 else []})
            else:
                out.append({"name": name, "path": rel, "type": "file"})
        return out

    def do_POST(self):
        route = self.path.split("?")[0]
        if route not in ("/api/open", "/api/save"):
            self.answer(404)
            return
        if not self.api_request() or not self.api_post():
            return
        n = self.headers.get("Content-Length", "")
        try:
            req = json.loads(self.rfile.read(int(n)).decode("utf-8")) if n.isdigit() else {}
        except ValueError:
            req = {}
        p = self.in_project(str(req.get("path", "")))
        if p is None:
            self.json_answer({"ok": False, "error": "outside the project"})
            return
        try:
            if route == "/api/open":
                text = self.read_text(p)
                if text is None:
                    self.json_answer({"ok": False, "error": "not UTF-8 text"})
                else:
                    self.json_answer({"ok": True, "path": req.get("path"), "text": text})
            elif p in self.undecodable:
                self.json_answer({"ok": False, "error": "not UTF-8 text: never saved from the page"})
            else:
                self.write_text(p, str(req.get("text", "")))
                self.json_answer({"ok": True, "path": req.get("path")})
        except OSError as e:
            self.json_answer({"ok": False, "error": str(e)})

    def do_GET(self):
        route = self.path.split("?")[0]
        if route == "/api/init":
            if self.api_request():
                root = os.path.dirname(self.project)
                try:
                    text = self.read_text(self.project)
                except FileNotFoundError:
                    text = ""             # a new file: the first save creates it
                self.json_answer({"file": os.path.basename(self.project), "content": text or "",
                                  "root": os.path.basename(root), "fileTree": self.tree(root, 2)})
            return
        if route == "/app.css":
            if self.css is None:
                self.answer(404)
                return
            body = open(self.css, "rb").read()
            self.send_response(200)
            self.send_header("Content-Type", "text/css")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if route == "/program.wasm":
            body = open(self.program, "rb").read()
            self.send_response(200)
            self.send_header("Content-Type", "application/wasm")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if route == "/file":
            if self.file_request():
                try:
                    with open(self.file, "rb") as f:
                        body = f.read()
                except FileNotFoundError:
                    self.answer(404, named=True)
                    return
                self.answer(200, body, named=True)
            return
        if route in ("/", "/index.html") and self.page is not None:
            body = open(self.page, "rb").read()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if route == "/" and self.project is not None:
            self.path = "/dom.html"       # the project's page: Veil in the vs.dom host
        super().do_GET()

    def do_PUT(self):
        if not self.file_request():
            return
        n = self.headers.get("Content-Length", "")
        if not n.isdigit():
            self.answer(411)
            return
        body = self.rfile.read(int(n))
        try:
            with open(self.file, "wb") as f:      # create or truncate, then the bytes: spit's own semantics
                f.write(body)
        except OSError:
            self.answer(500)
            return
        self.answer(204)

    def log_message(self, *a):
        pass


def open_page(url):
    """the desktop's browser on url, when there is a display to show it"""
    if sys.platform == "darwin":
        cmd = ["open", url]
    elif os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"):
        cmd = ["xdg-open", url]
    else:
        return
    try:
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError:
        pass


if __name__ == "__main__":
    args, file, want_open, argv, project, css, page = [], None, False, sys.argv[1:], None, None, None
    while argv:
        a = argv.pop(0)
        if a == "--file" and argv:
            file = argv.pop(0)
        elif a == "--project" and argv:
            project = argv.pop(0)
        elif a == "--css" and argv:
            css = argv.pop(0)
        elif a == "--page" and argv:
            page = argv.pop(0)
        elif a == "--open":
            want_open = True
        else:
            args.append(a)
    if not 1 <= len(args) <= 2:
        sys.exit("usage: serve.py <program.wasm> [port] [--file PATH] [--project FILE [--css CSS]] [--page FILE] [--open]")
    Handler.program = os.path.realpath(args[0])
    Handler.file = os.path.abspath(file) if file else None
    Handler.project = os.path.realpath(project) if project else None
    Handler.css = os.path.realpath(css) if css else None
    Handler.page = os.path.realpath(page) if page else None
    server = http.server.ThreadingHTTPServer(("127.0.0.1", int(args[1]) if len(args) > 1 else 8765),
                                             functools.partial(Handler, directory=HERE))
    port = server.server_address[1]
    Handler.hosts = ("127.0.0.1:%d" % port, "localhost:%d" % port)
    Handler.origins = tuple("http://" + h for h in Handler.hosts)
    url = "http://127.0.0.1:%d/" % port
    edge = (", file %s" % Handler.file if Handler.file
            else ", project %s" % Handler.project if Handler.project
            else ", page %s" % Handler.page if Handler.page else "")
    print("vs-term browser host: %s  (program %s%s)" % (url, Handler.program, edge), flush=True)
    if want_open:
        open_page(url)
    server.serve_forever()
