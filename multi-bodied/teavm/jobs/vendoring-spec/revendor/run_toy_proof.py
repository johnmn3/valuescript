#!/usr/bin/env python3
"""run_toy_proof.py — the revendor driver's miniature proof.
Runs six legs against the toy fixtures (make_toy.py first) and
tees everything to toy-proof.log. Legs:
  A carry    clean run, policy=carry: exit 0, VERIFY PASS, pin
             files written with the content, overlay carried,
             hosts.edn patch applied, added/removed files right
  B delta    planted non-overlay deltas: exit 4, census STOP-names
             both planted paths, target byte-unchanged
  C exclude  policy=exclude: dev file + CLAUDE.md dropped, rest ok
  D stale    wrong expected tip: exit 6 before anything is written
  E maxstep  --max-step 2 then full run: stage SKIPped by hash
  F kill     SIGKILL mid-write (delay hook), then resume: RESUME
             line, write hash-skips > 0, VERIFY PASS, final tree
             byte-identical to leg A's tree
"""
import os, sys, json, subprocess, signal, time, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import revendor as R
import make_toy as MT

HERE = os.path.dirname(os.path.abspath(__file__))
LOG = open(os.path.join(HERE, "toy-proof.log"), "w")
RESULTS = []

def log(s=""):
    print(s, flush=True); LOG.write(s + "\n"); LOG.flush()

def run_driver(manifest, extra_env=None, max_step=None, workdir=None):
    cmd = [sys.executable, os.path.join(HERE, "revendor.py"), "--manifest",
           os.path.join(HERE, "manifests", manifest)]
    if max_step is not None: cmd += ["--max-step", str(max_step)]
    if workdir: cmd += ["--workdir", workdir]
    env = dict(os.environ, **(extra_env or {}))
    r = subprocess.run(cmd, capture_output=True, text=True, env=env)
    for line in (r.stdout + r.stderr).splitlines(): log("  | " + line)
    return r.returncode, r.stdout + r.stderr

def leg(name, ok, detail=""):
    RESULTS.append(ok)
    log(f"LEG {name}: {'PASS' if ok else 'FAIL'} {detail}")

def rd(p):
    try: return open(p).read()
    except Exception: return None

def fresh_work(name):
    w = os.path.join(HERE, "work", name)
    shutil.rmtree(w, ignore_errors=True)
    return w

def main():
    log("=== TOY PROOF — revendor driver miniature (make_toy fixtures) ===")
    toy = os.path.join(HERE, "toy")

    # ---- LEG A: clean carry run
    log("--- LEG A: clean run, policy=carry (target-carry)")
    fresh_work("toy-carry")
    rc, outp = run_driver("toy-carry.json")
    t = os.path.join(toy, "target-carry")
    man = json.load(open(os.path.join(HERE, "manifests", "toy-carry.json")))
    checks = [
        rc == 0, "VERIFY PASS" in outp, "REVENDOR DONE" in outp,
        rd(os.path.join(t, "eve/EVE-PIN")) == man["eve"]["source"]["ref"] + "\n",
        rd(os.path.join(t, MT.VENDOR, "COHOST-PIN")) == man["cohost"]["source"]["ref"] + "\n",
        rd(os.path.join(t, "eve/adapters/crypto/teavm/src/eve/crypto.clj"))
            == rd(os.path.join(toy, "overlay/eve/adapters/crypto/teavm/src/eve/crypto.clj")),
        R.norm_ws(R.extract_entry(rd(os.path.join(t, "eve/hosts.edn")) or "", ":teavm")) == R.norm_ws(MT.VECTOR),
        os.path.exists(os.path.join(t, "eve/src/eve/numeric.cljc")),
        os.path.exists(os.path.join(t, "eve/doc/dev/notes.md")),       # carry keeps the 223 analog
        not os.path.exists(os.path.join(t, "eve/src/eve/legacy.cljc")),  # removed upstream file deleted
        os.path.exists(os.path.join(t, MT.VENDOR, "cohost/newseat.clj")),
        not os.path.exists(os.path.join(t, MT.VENDOR, "cohost/oldseat.clj")),
        "PLAN: replaced=" in outp,
    ]
    leg("A carry", all(checks), f"checks {sum(checks)}/{len(checks)} rc={rc}")

    # ---- LEG B: planted deltas stop the census, naming both
    log("--- LEG B: planted non-overlay deltas (target-delta)")
    fresh_work("toy-delta")
    td = os.path.join(toy, "target-delta")
    tip_before = R.listing_hash(R.local_tree(td))
    rc, outp = run_driver("toy-delta.json")
    tip_after = R.listing_hash(R.local_tree(td))
    checks = [rc == 4,
              "DELTA eve differ: eve/src/eve/atom.cljc" in outp,
              f"DELTA cohost differ: {MT.VENDOR}/cohost/atom.cljc" in outp,
              "CENSUS STOP" in outp, tip_before == tip_after]
    leg("B delta-stop", all(checks), f"checks {sum(checks)}/{len(checks)} rc={rc} target-unchanged={tip_before == tip_after}")

    # ---- LEG C: exclude policy
    log("--- LEG C: clean run, policy=exclude (target-exclude)")
    fresh_work("toy-exclude")
    rc, outp = run_driver("toy-exclude.json")
    t = os.path.join(toy, "target-exclude")
    checks = [rc == 0, "VERIFY PASS" in outp,
              not os.path.exists(os.path.join(t, "eve/doc/dev/notes.md")),
              not os.path.exists(os.path.join(t, "eve/CLAUDE.md")),
              os.path.exists(os.path.join(t, "eve/src/eve/numeric.cljc")),
              "dropped by policy=2" in outp]
    leg("C exclude", all(checks), f"checks {sum(checks)}/{len(checks)} rc={rc}")

    # ---- LEG D: stale expected tip
    log("--- LEG D: wrong expected tip (target-stale)")
    fresh_work("toy-stale")
    ts = os.path.join(toy, "target-stale")
    tip_before = R.listing_hash(R.local_tree(ts))
    rc, outp = run_driver("toy-stale.json")
    checks = [rc == 6, "STOP: target tip moved" in outp,
              R.listing_hash(R.local_tree(ts)) == tip_before]
    leg("D stale-tip", all(checks), f"checks {sum(checks)}/{len(checks)} rc={rc}")

    # ---- LEG E: max-step then resume (stage hash-skip)
    log("--- LEG E: --max-step 2, then full run (target-resume)")
    w = fresh_work("toy-resume")
    rc1, out1 = run_driver("toy-resume.json", max_step=2)
    rc2, out2 = run_driver("toy-resume.json")
    checks = [rc1 == 0, "MAX-STEP 2 REACHED" in out1, rc2 == 0,
              "STEP 1 stage SKIP" in out2, "VERIFY PASS" in out2]
    leg("E maxstep-resume", all(checks), f"checks {sum(checks)}/{len(checks)} rc={rc1}/{rc2}")

    # ---- LEG F: SIGKILL mid-write, then resume
    log("--- LEG F: kill -9 mid-write, then resume (target-kill)")
    tkill = MT.build_target("target-kill")
    mk = MT.manifest("toy-kill", tkill, "carry")
    with open(os.path.join(HERE, "manifests", "toy-kill.json"), "w") as f: json.dump(mk, f, indent=1)
    fresh_work("toy-kill")
    env = dict(os.environ, REVENDOR_FILE_DELAY_MS="25")
    proc = subprocess.Popen([sys.executable, os.path.join(HERE, "revendor.py"), "--manifest",
                             os.path.join(HERE, "manifests", "toy-kill.json")],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
    probe = os.path.join(tkill, "eve/src/eve/fill/f050.cljc")
    killed = False
    deadline = time.time() + 30
    while time.time() < deadline:
        if os.path.exists(probe) and "fill v2" in open(probe).read():
            proc.send_signal(signal.SIGKILL); killed = True; break
        if proc.poll() is not None: break
        time.sleep(0.05)
    out_kill, _ = proc.communicate()
    for line in out_kill.splitlines(): log("  | " + line)
    log(f"  kill delivered mid-write: {killed}")
    rc, outp = run_driver("toy-kill.json")
    import re
    m = re.search(r"hash-skipped=(\d+)", outp)
    nskip = int(m.group(1)) if m else 0
    same = R.listing_hash(R.local_tree(tkill)) == R.listing_hash(R.local_tree(os.path.join(toy, "target-carry")))
    checks = [killed, rc == 0, "RESUME" in outp, nskip > 0, "VERIFY PASS" in outp, same]
    leg("F kill-resume", all(checks), f"checks {sum(checks)}/{len(checks)} rc={rc} hash-skipped={nskip} tree==legA:{same}")

    log(f"=== TOY-PROOF: {sum(RESULTS)}/{len(RESULTS)} legs PASS ===")
    return 0 if all(RESULTS) else 1

if __name__ == "__main__":
    sys.exit(main())
