#!/usr/bin/env python3
"""vendor_eve.py — the deps.edn resolve step for VS's vendored deps.

The npm shape, for deps.edn: deps.edn declares the coordinates and
the pinned shas (eve/eve, cohost/cohost); this step resolves the
declaration into the tree. The vendored sources — eve/ and
vendor/cohost/ — are materialized by the fleet re-vendor driver
(VENDORING-SPEC.md §3 contract), hash-verified blob for blob
against the declared pins, and read directly by the toolchain
(scripts/vs-wasm-leg's eve_vs_roots). They are never a classpath
library and never loaded on top of VS: the Eve in VS is built in,
vendored code read directly.

One variable per number: the pins live ONLY in deps.edn. This
script reads them from deps.edn, generates the driver's manifest
from them, and prints the pins it enforces. The driver's static
contract shape (dest roots, the recorded-source census pattern,
the hosts.edn :vs patch step carried at its pinned value) is code
here, not data anywhere else.

The driver itself is fetched from its canonical bank
(johnmn3/atom.broker, lane-m/coord-mailbox,
teavm-driver/revendor/revendor.py) at the blob sha pinned below
and verified by git blob hash before it runs — the one driver,
never a copy in this repo.

Resumability: the driver writes its bank record only when a run
completes. If a run dies without recording an exit (kill, power),
the next run removes the vendored roots — derived state — and
materializes from empty, finishing byte-identical. A run that
exits, on any code, never triggers the wipe: a census stop (a
local edit inside the vendored copy) re-stops on the next run,
naming the file, and changes nothing.

Exit codes: the driver's, propagated (0 pass · 2 preflight stop ·
3 usage/io · 4 census stop, deltas named · 5 verify fail).
Wrapper-level failures (declaration unreadable, driver fetch or
hash mismatch) exit 3 with the reason on stderr.
"""
import base64, hashlib, importlib.util, json, os, re, shutil, subprocess, sys

# The one re-vendor driver, by content address. Provenance:
# lane-m/coord-mailbox teavm-driver/revendor/revendor.py.
DRIVER_REPO = "johnmn3/atom.broker"
DRIVER_BLOB = "b0c893a2d97eaa07a31d908d7759c05cdc5da4ff"

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def die(msg):
    print(f"vendor_eve: {msg}", file=sys.stderr)
    sys.exit(3)

def blob_sha(content: bytes) -> str:
    return hashlib.sha1(b"blob " + str(len(content)).encode() + b"\0" + content).hexdigest()

# ---------------------------------------------------------------- github
def gh_get_json(repo, path):
    """The fleet's GitHub read route — the same transport the
    driver itself uses (custom.legacy-github surrogate)."""
    sys.path.insert(0, "/opt/muse/skills/custom-connector-setup/bin")
    from dynamic_credentials import add_surrogate_to_request, read_json_response
    import urllib.request
    req = urllib.request.Request(f"https://api.github.com/repos/{repo}{path}",
                                 headers={"Accept": "application/vnd.github+json"})
    add_surrogate_to_request(req, "custom.github", allowed_hosts=["api.github.com"])
    with urllib.request.urlopen(req) as resp:
        return read_json_response(resp)

def gh_blob(repo, sha):
    d = gh_get_json(repo, f"/git/blobs/{sha}")
    return base64.b64decode(d["content"])

def gh_path_content(repo, ref, path):
    d = gh_get_json(repo, f"/contents/{path}?ref={ref}")
    return base64.b64decode(d["content"])

# ---------------------------------------------------------------- deps.edn
def read_declaration():
    """deps.edn -> {lib: (repo, sha)} for the two vendored deps.
    The declaration is the only pin file; anything unreadable or
    ambiguous stops loud."""
    text = open(os.path.join(ROOT, "deps.edn")).read()
    lines = [l for l in text.splitlines() if not l.lstrip().startswith(";")]
    body = "\n".join(lines)
    out = {}
    for lib in ("eve/eve", "cohost/cohost"):
        m = re.search(re.escape(lib) + r"\s*\{([^{}]*)\}", body)
        if not m:
            die(f"deps.edn: no {lib} declaration found — the vendored deps are declared there and nowhere else")
        url = re.search(r':git/url\s+"([^"]+)"', m.group(1))
        sha = re.search(r':git/sha\s+"([0-9a-f]{40})"', m.group(1))
        if not url or not sha:
            die(f"deps.edn: {lib} must declare :git/url and a 40-hex :git/sha")
        repo = re.sub(r"^https://github\.com/", "", url.group(1))
        repo = re.sub(r"\.git$", "", repo)
        out[lib] = (repo, sha.group(1))
    return out

# ---------------------------------------------------------------- driver
def fetch_driver(workdir):
    path = os.path.join(workdir, "revendor.py")
    if os.path.exists(path) and blob_sha(open(path, "rb").read()) == DRIVER_BLOB:
        return path
    try:
        content = gh_blob(DRIVER_REPO, DRIVER_BLOB)
    except Exception as e:
        die(f"cannot fetch the re-vendor driver ({DRIVER_REPO} blob {DRIVER_BLOB[:12]}): {e}")
    if blob_sha(content) != DRIVER_BLOB:
        die("fetched driver does not match its pinned blob sha — refusing to run it")
    with open(path, "wb") as f:
        f.write(content)
    return path

def load_driver(path):
    spec = importlib.util.spec_from_file_location("revendor", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

# ---------------------------------------------------------------- manifest
def build_manifest(decl, vs_value):
    eve_repo, eve_sha = decl["eve/eve"]
    coh_repo, coh_sha = decl["cohost/cohost"]
    return {
        "name": "vs",
        "target": {"kind": "local-dir", "root": ROOT},
        "eve": {
            "source": {"kind": "github", "repo": eve_repo, "ref": eve_sha, "tree_root": ""},
            "recorded_source": {"kind": "github", "repo": eve_repo, "tree_root": ""},
            "dest_prefix": "eve", "pin_path": "eve/EVE-PIN",
            "working_line_files": "carry",
        },
        "cohost": {
            "source": {"kind": "github", "repo": coh_repo, "ref": coh_sha, "tree_root": "src"},
            "recorded_source": {"kind": "github", "repo": coh_repo, "tree_root": "src"},
            "dest_prefix": "vendor/cohost", "pin_path": "vendor/cohost/COHOST-PIN",
        },
        "overlay": {
            "source": {"kind": "target"},
            "files": [],
            "hosts_edn_patch": {"path": "eve/hosts.edn", "key": ":vs", "value": vs_value},
        },
    }

# ---------------------------------------------------------------- recovery
def wipe_derived(workdir):
    for rel in ("eve", os.path.join("vendor", "cohost")):
        p = os.path.join(ROOT, rel)
        if os.path.isdir(p):
            shutil.rmtree(p)
    drv = os.path.join(workdir, "driver")
    if os.path.isdir(drv):
        shutil.rmtree(drv)

def recover(workdir):
    pin_path = os.path.join(ROOT, "eve", "EVE-PIN")
    recorded = open(pin_path).read().strip() if os.path.exists(pin_path) else None
    bank_path = os.path.join(workdir, "driver", "bank-record.json")
    banked = None
    if os.path.exists(bank_path):
        try: banked = json.load(open(bank_path)).get("eve_pin")
        except Exception: banked = None
    inflight = os.path.join(workdir, "inflight.json")
    if recorded is not None and banked == recorded:
        if os.path.exists(inflight):
            os.unlink(inflight)  # stale: the run banked before the wrapper died
        return
    if os.path.exists(inflight):
        print("vendor_eve: a previous resolve died without recording an exit — "
              "removing the derived vendored roots and materializing from empty")
        wipe_derived(workdir)
        os.unlink(inflight)

# ---------------------------------------------------------------- main
def main():
    os.chdir(ROOT)
    workdir = os.path.join(ROOT, ".git", "vendor-work")
    if not os.path.isdir(os.path.join(ROOT, ".git")):
        workdir = os.path.join(ROOT, ".vendor-work")
    os.makedirs(workdir, exist_ok=True)

    decl = read_declaration()
    eve_repo, eve_sha = decl["eve/eve"]
    coh_repo, coh_sha = decl["cohost/cohost"]
    print(f"vendor_eve: resolving deps.edn — eve/eve {eve_repo}@{eve_sha[:12]} -> eve/, "
          f"cohost/cohost {coh_repo}@{coh_sha[:12]} -> vendor/cohost/")

    driver_path = fetch_driver(workdir)
    driver = load_driver(driver_path)

    # The hosts.edn patch step carries the :vs row at its pinned
    # value — extracted from the pinned file itself, so the
    # vendored hosts.edn is byte-identical to the declaration's pin.
    try:
        hosts = gh_path_content(eve_repo, eve_sha, "hosts.edn").decode()
    except Exception as e:
        die(f"cannot read hosts.edn at the declared eve pin {eve_sha[:12]}: {e}")
    vs_value = driver.extract_entry(hosts, ":vs")
    if vs_value is None:
        die("hosts.edn at the declared eve pin carries no :vs row — nothing to vendor against")

    recover(workdir)

    man = build_manifest(decl, vs_value)
    man_path = os.path.join(workdir, "manifest.runtime.json")
    json.dump(man, open(man_path, "w"), indent=1, sort_keys=True)

    inflight = os.path.join(workdir, "inflight.json")
    json.dump({"eve_pin": eve_sha, "cohost_pin": coh_sha}, open(inflight, "w"))
    r = subprocess.run([sys.executable, driver_path,
                        "--manifest", man_path,
                        "--workdir", os.path.join(workdir, "driver")])
    if os.path.exists(inflight):
        os.unlink(inflight)
    if r.returncode == 0:
        print(f"vendor_eve: vendored eve/eve @{eve_sha[:12]} and cohost/cohost @{coh_sha[:12]} "
              f"are current (driver-verified, blob for blob)")
    return r.returncode

if __name__ == "__main__":
    sys.exit(main())
