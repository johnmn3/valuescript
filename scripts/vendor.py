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
MACHINERY_REF = "e0527f085e06b590c41d0bbb0633167427ad0bd6"  # cohost lane-m/vendoring-auto tip (locator only)
FILES = {  # tools/<name> in the cohost repo -> pinned git blob sha
    "vendoring.py": "90d749de2b421c292a84b1632b30ff596e5d42a4",
    "revendor.py": "b0c893a2d97eaa07a31d908d7759c05cdc5da4ff",
}
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def blob_sha(content: bytes) -> str:
    return hashlib.sha1(b"blob " + str(len(content)).encode() + b"\0" + content).hexdigest()

def fetch(path):
    sys.path.insert(0, "/opt/muse/skills/custom-connector-setup/bin")
    from dynamic_credentials import add_surrogate_to_request, read_json_response
    import urllib.request
    req = urllib.request.Request(
        f"https://api.github.com/repos/{MACHINERY_REPO}/contents/tools/{path}?ref={MACHINERY_REF}",
        headers={"Accept": "application/vnd.github+json"})
    add_surrogate_to_request(req, "custom.github", allowed_hosts=["api.github.com"])
    with urllib.request.urlopen(req) as resp:
        return base64.b64decode(read_json_response(resp)["content"])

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
            content = fetch(name)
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
