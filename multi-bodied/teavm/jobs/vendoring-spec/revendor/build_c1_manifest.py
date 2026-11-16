#!/usr/bin/env python3
"""build_c1_manifest.py — freeze the real c1 manifest at CURRENT
tips (run immediately before the dry-run; a moved tip after the
freeze stops the driver at preflight, by design). Fetches: branch
tips, c1's tree (for the 7 overlay blob SHAs at the canonical
source = c1 itself), and c1's hosts.edn (:teavm value verbatim —
the patch step carries exactly the branch's proven vector)."""
import os, sys, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import revendor as R

HERE = os.path.dirname(os.path.abspath(__file__))
AB, SCM, COH = "johnmn3/atom.broker", "SeniorCareMarket/eve", "johnmn3/cohost.cljc"
VENDOR = "multi-bodied/route2-teavm/vendor"
OVERLAY_PATHS = [
    "eve/adapters/crypto/teavm/src/eve/crypto.clj",
    "eve/adapters/http/teavm/src/eve/http.clj",
    "eve/adapters/http-server/teavm/src/eve/http_server.clj",
    "eve/adapters/journal-file/teavm/src/eve/journal_file.clj",
    "eve/adapters/process/teavm/src/eve/process.clj",
    "eve/adapters/region/teavm/src/eve/region.clj",
    "eve/adapters/thread/teavm/src/eve/thread_host.clj",
]

def main():
    tips = {
        "c1": R.gh_branch_tip(AB, "lane-m/teavm-c1"),
        "eve": R.gh_branch_tip(AB, "release/eve-0.9.3.2"),
        "cohost": R.gh_branch_tip(COH, "main"),
        "baseline": R.gh_branch_tip(SCM, "main"),
        "abmain": R.gh_branch_tip(AB, "main"),
        "export": R.gh_branch_tip(SCM, "release/eve-0.9.3.2"),
    }
    c1_tree = R.gh_tree(AB, tips["c1"])
    files = []
    for p in OVERLAY_PATHS:
        if p not in c1_tree: raise SystemExit(f"overlay file missing on c1: {p}")
        files.append({"path": p, "sha": c1_tree[p]})
    hosts = R.gh_blob(AB, c1_tree["eve/hosts.edn"]).decode()
    vector = R.extract_entry(hosts, ":teavm")
    if not vector: raise SystemExit("no :teavm entry in c1 hosts.edn")
    # the patch step's comment block: the comment lines directly
    # above the :teavm entry in c1's proven hosts.edn
    ks = None
    s0, e0 = R._form_span(hosts, 0)
    i = s0 + 1
    while ks is None:
        j = i
        while j < e0 - 1 and (hosts[j] in " \t\r\n," or hosts[j] == ";"):
            if hosts[j] == ";":
                while j < e0 - 1 and hosts[j] != "\n": j += 1
            else: j += 1
        a, b = R._form_span(hosts, j)
        if hosts[a:b] == ":teavm": ks = a
        else:
            _, i = R._form_span(hosts, b)
    lines = hosts[:ks].splitlines()
    comment_lines = []
    for ln in reversed(lines):
        if ln.strip().startswith(";;"): comment_lines.append(ln.strip())
        elif ln.strip() == "": continue
        else: break
    comment = "\n".join(reversed(comment_lines))
    print(f"patch comment block ({len(comment_lines)} lines): {comment[:80]}...")
    man = {
        "name": "c1",
        "target": {"kind": "github-branch", "repo": AB, "branch": "lane-m/teavm-c1",
                   "expected_tip": tips["c1"], "allow_write": False},
        "eve": {"source": {"kind": "github", "repo": AB, "ref": tips["eve"], "tree_root": ""},
                "baseline": {"kind": "github", "repo": SCM, "ref": tips["baseline"], "tree_root": ""},
                "dest_prefix": "eve", "pin_path": "eve/EVE-PIN",
                "working_line_files": "carry",
                "filter_source": {"kind": "github", "repo": AB, "ref": tips["abmain"],
                                  "path": "release/eve/exclude",
                                  "export": {"kind": "github", "repo": SCM, "ref": tips["export"],
                                             "tree_root": ""}}},
        "cohost": {"source": {"kind": "github", "repo": COH, "ref": tips["cohost"], "tree_root": "src"},
                   "recorded_source": {"kind": "github", "repo": COH, "tree_root": "src"},
                   "dest_prefix": f"{VENDOR}/cohost", "pin_path": f"{VENDOR}/COHOST-PIN"},
        "overlay": {"source": {"kind": "target"}, "files": files,
                    "hosts_edn_patch": {"path": "eve/hosts.edn", "key": ":teavm", "value": vector,
                                        "comment": comment}},
    }
    outp = os.path.join(HERE, "manifests", "c1.json")
    with open(outp, "w") as f: json.dump(man, f, indent=1)
    print(f"c1 manifest frozen: target tip {tips['c1'][:12]} eve pin {tips['eve'][:12]} "
          f"cohost pin {tips['cohost'][:12]} baseline {tips['baseline'][:12]}")
    print(f"overlay: {len(files)} files; :teavm vector {len(vector)} chars verbatim from c1 hosts.edn")
    return 0

if __name__ == "__main__":
    sys.exit(main())
