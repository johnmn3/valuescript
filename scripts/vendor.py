#!/usr/bin/env python3
"""vendor.py — VS's vendored libraries (deps.edn :cohost/vendor), through cohost's tools/vendor.py.

The tool is cohost's; VS pins it in deps.edn under :cohost/vendor-tool (:git/url, :git/sha). This script fetches that
one file with plain git (a cache under ~/.cache/cohost/vendor, or $COHOST_VENDOR_CACHE) and runs it on this tree.
COHOST_ROOT=<a cohost checkout> runs that checkout's tools/vendor.py instead, for work on the tool itself.

  python3 scripts/vendor.py [sync]                  bring the declared libs in, or carry local edits onto a new pin
  python3 scripts/vendor.py status | diff           local edits against each lib's PIN
  python3 scripts/vendor.py contribute eve/eve --branch <name> | --patch <file>
  python3 scripts/vendor.py check                   PIN == declared pin, no conflict markers (a fast gate)

The rest of the contract is the tool's own docstring (cohost.cljc tools/vendor.py, VENDORING.md).
"""
import os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def tool_pin():
    t = open(os.path.join(ROOT, "deps.edn"), encoding="utf-8").read()
    m = re.search(r':cohost/vendor-tool\s*\{\s*:git/url\s+"([^"]+)"\s+:git/sha\s+"([0-9a-f]{40})"\s*\}', t)
    if not m:
        sys.exit("vendor: deps.edn has no :cohost/vendor-tool {:git/url \"…\" :git/sha \"<40 hex>\"}")
    return m.group(1), m.group(2)


def tool():
    if os.environ.get("COHOST_ROOT"):
        return os.path.join(os.environ["COHOST_ROOT"], "tools", "vendor.py")
    url, sha = tool_pin()
    cache = os.environ.get("COHOST_VENDOR_CACHE") or os.path.join(os.path.expanduser("~"), ".cache", "cohost", "vendor")
    out = os.path.join(cache, "tool", sha, "vendor.py")
    if os.path.isfile(out):
        return out
    repo = os.path.join(cache, re.sub(r"[^A-Za-z0-9._-]+", "_", url) + ".git")
    if not os.path.isdir(repo):
        os.makedirs(repo)
        subprocess.run(["git", "-C", repo, "init", "-q", "--bare"], check=True)
    have = lambda: subprocess.run(["git", "-C", repo, "cat-file", "-e", sha + "^{commit}"],
                                  capture_output=True).returncode == 0
    if not have():
        subprocess.run(["git", "-C", repo, "fetch", "-q", "--depth", "1", url, sha])
    if not have():
        subprocess.run(["git", "-C", repo, "fetch", "-q", url, sha], check=True)
    body = subprocess.run(["git", "-C", repo, "show", f"{sha}:tools/vendor.py"], capture_output=True, check=True).stdout
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out + ".tmp", "wb") as f:
        f.write(body)
    os.replace(out + ".tmp", out)
    return out


if __name__ == "__main__":
    args = sys.argv[1:] or ["sync"]
    if args[0] in ("-h", "--help"):
        print(__doc__)
        sys.exit(0)
    sys.exit(subprocess.run([sys.executable, tool(), *args, "--root", ROOT]).returncode)
