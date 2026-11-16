#!/usr/bin/env python3
"""make_toy.py — generate the revendor driver's toy fixtures +
toy manifests deterministically (rerunnable; wipes toy/ first).

Toy world, mirroring the real one at miniature scale:
  eve-new/     the working line (Eve source, new pin)
  eve-base/    the recorded baseline (older export; census baseline)
  cohost-new/  cohost main (new pin), src/cohost/**
  cohost-pin/  the recorded cohost pin's tree
  overlay/     canonical overlay source (target-path layout)
  filter/      the toy export filter (exclude globs)
  target-*     pristine targets: eve-base + overlay + hand-formatted
               hosts.edn patch, vendor == recorded pin, COHOST-PIN
               written, NO EVE-PIN (mirrors the real branches)
  target-delta pristine + two planted NON-OVERLAY deltas (eve atom,
               vendor atom) — the V1/V2 analog; its manifest freezes
               the post-plant tip, exactly as a real freeze would
  target-stale pristine; its manifest names a WRONG expected tip
               (the tip-guard leg)
Pins for local fixtures = the listing hash of the fixture tree
(the driver's local pin definition). 120 filler files differ
between base and new so the write step has a real window for the
kill/resume leg (with REVENDOR_FILE_DELAY_MS).
"""
import os, sys, json, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import revendor as R

HERE = os.path.dirname(os.path.abspath(__file__))
TOY = os.path.join(HERE, "toy")
VENDOR = "multi-bodied/route2-teavm/vendor"
VECTOR = "[eve.adapters.crypto/teavm eve.adapters.region/teavm eve.adapters.thread/teavm]"
NFILL = 120

def w(root, rel, text):
    p = os.path.join(root, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w") as f: f.write(text)

def build_sources():
    en, eb = os.path.join(TOY, "eve-new"), os.path.join(TOY, "eve-base")
    w(eb, "hosts.edn", "{:jvm [eve.adapters.region/jvm eve.adapters.atom/jvm]\n :clj [eve.adapters.region/jvm]}\n")
    w(en, "hosts.edn", "{:jvm [eve.adapters.region/jvm eve.adapters.atom/jvm]\n :clj [eve.adapters.region/jvm eve.adapters.thread/jvm]}\n")
    w(eb, "src/eve/atom.cljc", "(ns eve.atom) ;; v1 baseline\n")
    w(en, "src/eve/atom.cljc", "(ns eve.atom) ;; v2 working line\n")
    w(eb, "src/eve/core.cljc", "(ns eve.core) ;; unchanged\n")
    w(en, "src/eve/core.cljc", "(ns eve.core) ;; unchanged\n")
    w(en, "src/eve/numeric.cljc", "(ns eve.numeric) ;; NEW on the working line\n")
    w(eb, "src/eve/legacy.cljc", "(ns eve.legacy) ;; removed on the working line\n")
    w(eb, "doc/guide.md", "# guide\n")
    w(en, "doc/guide.md", "# guide\n")
    w(en, "doc/dev/notes.md", "working-line-only dev notes (the 223 analog)\n")
    w(en, "CLAUDE.md", "agent config (export-filtered)\n")
    w(eb, "adapters/region/jvm/src/eve/region.clj", "(ns eve.region) ;; jvm\n")
    w(en, "adapters/region/jvm/src/eve/region.clj", "(ns eve.region) ;; jvm\n")
    for i in range(NFILL):
        w(eb, f"src/eve/fill/f{i:03d}.cljc", f"(ns eve.fill.f{i:03d}) ;; fill v1\n")
        w(en, f"src/eve/fill/f{i:03d}.cljc", f"(ns eve.fill.f{i:03d}) ;; fill v2\n")
    cn, cp = os.path.join(TOY, "cohost-new"), os.path.join(TOY, "cohost-pin")
    w(cp, "src/cohost/boot.cljc", "(ns cohost.boot) ;; v1 pin\n")
    w(cn, "src/cohost/boot.cljc", "(ns cohost.boot) ;; v2 main\n")
    w(cp, "src/cohost/atom.cljc", "(ns cohost.atom) ;; v1\n")
    w(cn, "src/cohost/atom.cljc", "(ns cohost.atom) ;; v1\n")
    w(cp, "src/cohost/core.cljc", "(ns cohost.core)\n")
    w(cn, "src/cohost/core.cljc", "(ns cohost.core)\n")
    w(cn, "src/cohost/newseat.clj", "(ns cohost.newseat) ;; new upstream file\n")
    w(cp, "src/cohost/oldseat.clj", "(ns cohost.oldseat) ;; dropped upstream\n")
    ov = os.path.join(TOY, "overlay")
    w(ov, "eve/adapters/crypto/teavm/src/eve/crypto.clj", "(ns eve.crypto) ;; :teavm overlay\n")
    w(ov, "eve/adapters/region/teavm/src/eve/region.clj", "(ns eve.region) ;; :teavm overlay\n")
    w(os.path.join(TOY, "filter"), "exclude", "# toy export filter\nCLAUDE.md\ndoc/dev/\n")
    # the export's path set (the collation's subset — the 223 analog
    # lives here, NOT in the globs): no doc/dev/, no CLAUDE.md.
    ex = os.path.join(TOY, "eve-export")
    for rel in ["hosts.edn", "src/eve/atom.cljc", "src/eve/core.cljc", "src/eve/numeric.cljc",
                "doc/guide.md", "adapters/region/jvm/src/eve/region.clj"]:
        srcp = os.path.join(en, rel)
        dstp = os.path.join(ex, rel)
        os.makedirs(os.path.dirname(dstp), exist_ok=True)
        shutil.copyfile(srcp, dstp)
    for i in range(NFILL):
        rel = f"src/eve/fill/f{i:03d}.cljc"
        dstp = os.path.join(ex, rel)
        os.makedirs(os.path.dirname(dstp), exist_ok=True)
        shutil.copyfile(os.path.join(en, rel), dstp)

def build_target(name, plant_delta=False):
    t = os.path.join(TOY, name)
    eb = os.path.join(TOY, "eve-base")
    for rel, sha in R.local_tree(eb).items():
        dst = os.path.join(t, "eve", rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(os.path.join(eb, rel), dst)
    ov = os.path.join(TOY, "overlay")
    for rel in R.local_tree(ov):
        dst = os.path.join(t, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(os.path.join(ov, rel), dst)
    # hosts.edn: baseline + the :teavm patch, hand-formatted
    # (entry first, vector split across lines) — the census must
    # verify this at EDN level, not by bytes.
    w(t, "eve/hosts.edn",
      "{;; Toy seat. Region windows are the imported eve.region memory.\n"
      " :teavm [eve.adapters.crypto/teavm\n          eve.adapters.region/teavm eve.adapters.thread/teavm]\n"
      " :jvm [eve.adapters.region/jvm eve.adapters.atom/jvm]\n\n :clj [eve.adapters.region/jvm]}\n")
    cp = os.path.join(TOY, "cohost-pin")
    for rel in R.local_tree(cp):
        assert rel.startswith("src/cohost/")
        dst = os.path.join(t, VENDOR, "cohost", rel[len("src/cohost/"):])
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(os.path.join(cp, rel), dst)
    w(t, f"{VENDOR}/COHOST-PIN", pin_of(cp) + "\n")
    if plant_delta:
        with open(os.path.join(t, "eve/src/eve/atom.cljc"), "a") as f: f.write(";; PLANTED local delta (V-analog)\n")
        with open(os.path.join(t, VENDOR, "cohost/atom.cljc"), "a") as f: f.write(";; PLANTED local delta (V-analog)\n")
    return t

def pin_of(root): return R.listing_hash(R.local_tree(root))
def tip_of(root): return R.listing_hash(R.local_tree(root))

def manifest(name, target_dir, policy, tip=None):
    toy = TOY
    return {
        "name": name,
        "target": {"kind": "local-dir", "root": target_dir, "expected_tip": tip if tip is not None else tip_of(target_dir)},
        "eve": {"source": {"kind": "local-dir", "root": f"{toy}/eve-new", "ref": pin_of(f"{toy}/eve-new"), "tree_root": ""},
                "baseline": {"kind": "local-dir", "root": f"{toy}/eve-base", "ref": pin_of(f"{toy}/eve-base"), "tree_root": ""},
                "dest_prefix": "eve", "pin_path": "eve/EVE-PIN",
                "working_line_files": policy,
                "filter_source": {"kind": "local-dir", "root": f"{toy}/filter", "path": "exclude",
                                  "export": {"kind": "local-dir", "root": f"{toy}/eve-export",
                                             "ref": pin_of(f"{toy}/eve-export"), "tree_root": ""}}},
        "cohost": {"source": {"kind": "local-dir", "root": f"{toy}/cohost-new", "ref": pin_of(f"{toy}/cohost-new"), "tree_root": "src"},
                   "recorded_source": {"kind": "local-dir", "root": f"{toy}/cohost-pin", "tree_root": "src"},
                   "dest_prefix": f"{VENDOR}/cohost", "pin_path": f"{VENDOR}/COHOST-PIN"},
        "overlay": {"source": {"kind": "local-dir", "root": f"{toy}/overlay"},
                    "files": [{"path": p, "sha": R.file_blob_sha(os.path.join(toy, "overlay", p))}
                              for p in ["eve/adapters/crypto/teavm/src/eve/crypto.clj",
                                        "eve/adapters/region/teavm/src/eve/region.clj"]],
                    "hosts_edn_patch": {"path": "eve/hosts.edn", "key": ":teavm", "value": VECTOR,
                                        "comment": ";; Toy seat. Region windows are the imported eve.region memory."}},
    }

def main():
    if os.path.exists(TOY): shutil.rmtree(TOY)
    os.makedirs(TOY)
    build_sources()
    mans = {}
    for name, policy in [("toy-carry", "carry"), ("toy-exclude", "exclude"), ("toy-resume", "carry")]:
        tdir = build_target(f"target-{name[4:]}")
        mans[name] = manifest(name, tdir, policy)
    tdelta = build_target("target-delta", plant_delta=True)
    mans["toy-delta"] = manifest("toy-delta", tdelta, "carry")
    tstale = build_target("target-stale")
    mans["toy-stale"] = manifest("toy-stale", tstale, "carry", tip=tip_of(tdelta))  # wrong on purpose
    mdir = os.path.join(HERE, "manifests")
    os.makedirs(mdir, exist_ok=True)
    for name, m in mans.items():
        with open(os.path.join(mdir, f"{name}.json"), "w") as f: json.dump(m, f, indent=1)
        print(f"manifest {name}: target tip {m['target']['expected_tip'][:16]} eve pin {m['eve']['source']['ref'][:16]}")
    print("TOY BUILT", TOY)

if __name__ == "__main__":
    main()
