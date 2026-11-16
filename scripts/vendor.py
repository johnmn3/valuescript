#!/usr/bin/env python3
"""vendor.py — VS's vendoring invocation. The machinery is not
here: vendoring is cohost's functionality (johnmn3/cohost.cljc,
tools/vendoring.py over the one re-vendor driver), and VS's part
is the declaration in deps.edn plus this call.

What this script does, and all it does: fetch cohost's vendoring
module and the driver from the cohost repo at the content pins
below (git blob hashes, verified before anything runs — the ref
is only a locator), cache them under .git/vendor-work/machinery,
and exec the module against this tree. The module reads deps.edn,
generates the driver manifest from the declaration, and resolves:
eve/ and vendor/cohost/ materialized hash-verified, planted-delta
stopped, resumable. Fixes to the machinery land in cohost.cljc;
bumping the pins below is how VS takes them.
"""
import base64, hashlib, json, os, subprocess, sys

MACHINERY_REPO = "johnmn3/cohost.cljc"
MACHINERY_REF = "bc80d37a17e267db805ec8393c2f43773c80bf41"  # a cohost.cljc commit carrying the tools (locator only)
FILES = {  # tools/<name> in the cohost repo -> pinned git blob sha
    "vendoring.py": "76ebeb1f9e5a31a0a931654271a67ed70289a2e9",
    "revendor.py": "50c615b72368b21a7110f337132bbf4d19ce260c",
}
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def blob_sha(content: bytes) -> str:
    return hashlib.sha1(b"blob " + str(len(content)).encode() + b"\0" + content).hexdigest()

HELPER = "/opt/muse/skills/custom-connector-setup/bin"

def fetch_api(path):
    sys.path.insert(0, HELPER)
    from dynamic_credentials import add_surrogate_to_request, read_json_response
    import urllib.request
    req = urllib.request.Request(
        f"https://api.github.com/repos/{MACHINERY_REPO}/contents/tools/{path}?ref={MACHINERY_REF}",
        headers={"Accept": "application/vnd.github+json"})
    add_surrogate_to_request(req, "custom.github", allowed_hosts=["api.github.com"])
    with urllib.request.urlopen(req) as resp:
        return base64.b64decode(read_json_response(resp)["content"])

def fetch_git(path, cache):
    """The same file by plain git, for a seat with git access to the cohost repo and no API helper: the
    commit is fetched by sha into a bare cache and the file read from it. COHOST_VENDOR_GIT_REMOTES
    ("owner/repo=<url or path>,...") names a remote other than github.com, as in the driver."""
    remote = f"https://github.com/{MACHINERY_REPO}.git"
    for ent in os.environ.get("COHOST_VENDOR_GIT_REMOTES", "").split(","):
        k, _, v = ent.partition("=")
        if k.strip() == MACHINERY_REPO and v.strip():
            remote = v.strip()
    d = os.path.join(cache, "cohost.git")
    if not os.path.isdir(d):
        subprocess.run(["git", "init", "-q", "--bare", d], check=True)
    if subprocess.run(["git", "-C", d, "cat-file", "-e", MACHINERY_REF], capture_output=True).returncode != 0:
        subprocess.run(["git", "-C", d, "fetch", "-q", "--depth", "1", remote, MACHINERY_REF], check=True)
    return subprocess.run(["git", "-C", d, "show", f"{MACHINERY_REF}:tools/{path}"], check=True, capture_output=True).stdout

def fetch(path, cache):
    t = os.environ.get("COHOST_VENDOR_TRANSPORT", "")
    if t not in ("api", "git"):
        t = "api" if os.path.isdir(HELPER) else "git"
    return fetch_api(path) if t == "api" else fetch_git(path, cache)

def main():
    cache = os.path.join(ROOT, ".git", "vendor-work", "machinery")
    if not os.path.isdir(os.path.join(ROOT, ".git")):
        cache = os.path.join(ROOT, ".vendor-work", "machinery")
    os.makedirs(cache, exist_ok=True)
    for name, want in FILES.items():
        dest = os.path.join(cache, name)
        if os.path.exists(dest) and blob_sha(open(dest, "rb").read()) == want:
            continue
        try:
            content = fetch(name, cache)
        except Exception as e:
            print(f"vendor: cannot fetch cohost's tools/{name}: {e}", file=sys.stderr)
            return 3
        if blob_sha(content) != want:
            print(f"vendor: tools/{name} from {MACHINERY_REPO} does not match its pinned blob — refusing to run it",
                  file=sys.stderr)
            return 3
        with open(dest, "wb") as f:
            f.write(content)
    r = subprocess.run([sys.executable, os.path.join(cache, "vendoring.py"), ROOT], cwd=ROOT)
    return r.returncode

if __name__ == "__main__":
    sys.exit(main())
