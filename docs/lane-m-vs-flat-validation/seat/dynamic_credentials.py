"""dynamic_credentials — a seat stand-in (lane-m/vs-flat-validation, 2026-11-16).

cohost's vendoring (tools/vendoring.py, tools/revendor.py) and VS's scripts/vendor.py read GitHub's REST API through
a helper of this name at /opt/muse/skills/custom-connector-setup/bin. A seat that has git access to the repositories
but not that helper installs this file there. It answers the reads the machinery makes — a branch's tip, a tree
listing, a blob, a file's content at a ref — from git (`git ls-remote`, `git fetch <sha>`, `git cat-file`), in the JSON
shapes of the REST API. It decides nothing: every byte the driver writes is still checked by the driver against the
pin (blob sha by blob sha). A write (POST/PATCH: the driver's remote bank) or an unknown path is refused, HTTP 501.

Install:  mkdir -p /opt/muse/skills/custom-connector-setup/bin && cp dynamic_credentials.py <there>
Clones:   VENDOR_GIT_CLONES="owner/name=/path:owner/name=/path" names existing clones; otherwise a bare clone is
          made under ~/.cache/vendor-git/.
"""
import base64, email.message, io, json, os, subprocess, urllib.error, urllib.parse, urllib.request, urllib.response

def _clone(repo):
    for kv in os.environ.get("VENDOR_GIT_CLONES", "").split(":"):
        if kv.startswith(repo + "="): return kv.split("=", 1)[1]
    d = os.path.expanduser("~/.cache/vendor-git/" + repo.replace("/", "_") + ".git")
    if not os.path.isdir(d):
        os.makedirs(os.path.dirname(d), exist_ok=True)
        subprocess.run(["git", "init", "-q", "--bare", d], check=True)
        subprocess.run(["git", "-C", d, "remote", "add", "origin", "https://github.com/" + repo], check=True)
    return d

def _git(repo, *a, binary=False):
    r = subprocess.run(["git", "-C", _clone(repo)] + list(a), capture_output=True)
    if r.returncode != 0: raise IOError("git %s: %s" % (" ".join(a), r.stderr.decode(errors="replace")[-300:]))
    return r.stdout if binary else r.stdout.decode()

def _have(repo, sha):
    return subprocess.run(["git", "-C", _clone(repo), "cat-file", "-e", sha], capture_output=True).returncode == 0

def _ensure(repo, ref):
    if not _have(repo, ref): _git(repo, "fetch", "-q", "--depth=1", "origin", ref)

def _tree(repo, ref, recursive):
    _ensure(repo, ref)
    out = []
    for l in _git(repo, "ls-tree", *(["-r", "-t"] if recursive else []), ref).splitlines():
        meta, path = l.split("\t", 1); mode, typ, sha = meta.split()
        out.append({"path": path, "mode": mode, "type": typ, "sha": sha})
    return {"sha": ref, "tree": out, "truncated": False}

def _answer(method, url):
    u = urllib.parse.urlsplit(url); parts = u.path.split("/")
    if method != "GET" or u.netloc != "api.github.com" or len(parts) < 5 or parts[1] != "repos": return None
    repo = parts[2] + "/" + parts[3]; rest = [urllib.parse.unquote(p) for p in parts[4:]]; q = urllib.parse.parse_qs(u.query)
    if rest[0] == "branches" and len(rest) >= 2:
        b = "/".join(rest[1:]); o = _git(repo, "ls-remote", "origin", "refs/heads/" + b).split()
        if not o: raise IOError("no such branch " + b)
        return {"name": b, "commit": {"sha": o[0]}}
    if rest[:2] == ["git", "trees"] and len(rest) == 3: return _tree(repo, rest[2], "recursive" in q)
    if rest[:2] == ["git", "blobs"] and len(rest) == 3:
        c = _git(repo, "cat-file", "blob", rest[2], binary=True)
        return {"sha": rest[2], "size": len(c), "encoding": "base64", "content": base64.b64encode(c).decode()}
    if rest[0] == "contents" and "ref" in q:
        ref = q["ref"][0]; _ensure(repo, ref)
        c = _git(repo, "cat-file", "blob", ref + ":" + "/".join(rest[1:]), binary=True)
        return {"encoding": "base64", "content": base64.b64encode(c).decode(), "size": len(c)}
    return None

class _Git(urllib.request.HTTPSHandler):
    def https_open(self, req):
        url = req.full_url
        if urllib.parse.urlsplit(url).netloc != "api.github.com": return super().https_open(req)
        try: d = _answer(req.get_method(), url)
        except IOError as e: raise urllib.error.HTTPError(url, 404, str(e), email.message.Message(), io.BytesIO(str(e).encode()))
        if d is None: raise urllib.error.HTTPError(url, 501, "seat stand-in: not served from git", email.message.Message(), io.BytesIO(b""))
        h = email.message.Message(); h["content-type"] = "application/json"
        r = urllib.response.addinfourl(io.BytesIO(json.dumps(d).encode()), h, url, 200); r.msg = "OK"
        return r

_installed = False
def add_surrogate_to_request(req, name, allowed_hosts=None):
    global _installed
    if not _installed:
        urllib.request.install_opener(urllib.request.build_opener(_Git())); _installed = True
    return req

def read_json_response(resp):
    return json.loads(resp.read())
