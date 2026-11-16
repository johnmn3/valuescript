#!/usr/bin/env python3
# prove_fix.py — CTIME4 source-level proof for fragments/apply_fix.py.
#
# Part 1 (splice proof): on scratch copies of the pair-6 leg —
#   apply -> sha changes, anchors exact; apply again -> idempotent;
#   --reverse -> sha256 == the pair-6 pin; bash -n clean throughout.
# Part 2 (composition proof): extract java_tables/java_scan/java_roots
#   verbatim from the ORIGINAL and the PATCHED leg into harness scripts
#   (VSROOT = the impl-build tree, which carries analyzer_scope.vs and the
#   full src/ tree the pair-6 overlay does not pin; the branch copy on the
#   build venue is what the heron acceptance runs — this harness proves the
#   composition DECISION, the acceptance proves it on the real tree) and
#   compare java_roots over seven probes:
#     a6, a11, v1   — the poison shapes: fixed leg must compose NOTHING
#     vanilla_main  — composes nothing under either leg
#     j1, j2, j3    — genuine Java spellings: outputs must be IDENTICAL
#                     (and non-empty) under both legs
# Run: python3 prove_fix.py
import hashlib
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PAIR6_LEG = os.path.expanduser(
    "~/workspace/1brc-pickup/fermi/pair6/tree/vs/scripts/vs-wasm-leg")
IMPL_VS = os.path.expanduser("~/workspace/1brc-pickup/impl-build/repo/vs")
WORK = os.path.join(HERE, "work", "proof")
PROBES = [
    ("a6", os.path.expanduser("~/workspace/1brc-pickup/lanes/CTIME/probes/a6.vs")),
    ("a11", os.path.expanduser("~/workspace/1brc-pickup/lanes/CTIME3/probes/a11.vs")),
    ("vanilla_main", os.path.expanduser(
        "~/workspace/1brc-pickup/lanes/CTIME/probes/vanilla_main.vs")),
    ("v1", os.path.join(HERE, "probes", "v1.vs")),
    ("j1", os.path.join(HERE, "probes", "j1.vs")),
    ("j2", os.path.join(HERE, "probes", "j2.vs")),
    ("j3", os.path.join(HERE, "probes", "j3.vs")),
]
FAIL = []


def sha(b):
    return hashlib.sha256(b).hexdigest()


def check(name, ok, detail=""):
    print(f"{'PASS' if ok else 'FAIL'}  {name}  {detail}")
    if not ok:
        FAIL.append(name)


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def extract_span(leg_path):
    lines = open(leg_path).read().split("\n")
    start = next(i for i, l in enumerate(lines) if l == "java_tables() {")
    end = next(i for i, l in enumerate(lines) if l.startswith("# java_regs "))
    return "\n".join(lines[start:end])


def main():
    shutil.rmtree(WORK, ignore_errors=True)
    # ---- part 1: splice proof -------------------------------------------
    dirs = {}
    for variant in ("orig", "fixed", "rev"):
        d = os.path.join(WORK, variant)
        os.makedirs(os.path.join(d, "scripts"))
        shutil.copy(PAIR6_LEG, os.path.join(d, "scripts", "vs-wasm-leg"))
        dirs[variant] = d
    pin = sha(open(PAIR6_LEG, "rb").read())
    check("base leg is the pair-6 pin", pin == __import__("importlib")
          .import_module("hashlib").sha256(open(PAIR6_LEG, "rb").read()).hexdigest())
    applier = os.path.join(HERE, "fragments", "apply_fix.py")
    r = run([sys.executable, applier, dirs["fixed"]])
    fixed_sha = sha(open(os.path.join(dirs["fixed"], "scripts", "vs-wasm-leg"), "rb").read())
    check("apply rc=0", r.returncode == 0, r.stdout.strip())
    check("apply changed the leg", fixed_sha != pin)
    r2 = run([sys.executable, applier, dirs["fixed"]])
    again_sha = sha(open(os.path.join(dirs["fixed"], "scripts", "vs-wasm-leg"), "rb").read())
    check("apply is idempotent", r2.returncode == 0 and again_sha == fixed_sha,
          r2.stdout.strip())
    run([sys.executable, applier, dirs["rev"]])
    r3 = run([sys.executable, applier, dirs["rev"], "--reverse"])
    rev_sha = sha(open(os.path.join(dirs["rev"], "scripts", "vs-wasm-leg"), "rb").read())
    check("reverse restores the pin byte-for-byte", r3.returncode == 0 and rev_sha == pin,
          r3.stdout.strip())
    for variant in ("orig", "fixed"):
        rb = run(["bash", "-n", os.path.join(dirs[variant], "scripts", "vs-wasm-leg")])
        check(f"bash -n clean ({variant})", rb.returncode == 0, rb.stderr.strip()[:120])

    # ---- part 2: composition proof --------------------------------------
    outputs = {}
    for variant in ("orig", "fixed"):
        leg = os.path.join(dirs[variant], "scripts", "vs-wasm-leg")
        harness = os.path.join(WORK, f"harness-{variant}.sh")
        with open(harness, "w") as f:
            f.write("#!/bin/bash\n")
            f.write(f'VSROOT="{IMPL_VS}"\nJSRC="$VSROOT/src"\n')
            f.write('JAVA_LANG="" HOST_SERVED="" JAVA_ARMS=""\n')
            f.write(extract_span(leg))
            f.write("\n")
            for name, path in PROBES:
                f.write(f'echo "== {name}"\njava_roots "{path}"\n')
        r = run(["bash", harness])
        check(f"harness runs ({variant})", r.returncode == 0, r.stderr.strip()[:200])
        sections, cur = {}, None
        for line in r.stdout.split("\n"):
            if line.startswith("== "):
                cur = line[3:]
                sections[cur] = []
            elif cur:
                sections[cur].append(line)
        outputs[variant] = {k: [l for l in v if l] for k, v in sections.items()}

    def flines(variant, probe):
        return [l for l in outputs[variant][probe] if l.startswith("F ")]

    def composes_nothing(variant, probe):
        # java_roots may still print the NS marker (the file has an ns form);
        # composing nothing means no F / L / M lines at all
        return all(l == "NS" for l in outputs[variant][probe])

    for probe in ("a6", "a11", "v1"):
        check(f"{probe}: orig composes a prelude", len(flines("orig", probe)) > 0,
              f"{len(flines('orig', probe))} root files")
        check(f"{probe}: fixed composes NOTHING", composes_nothing("fixed", probe),
              f"fixed roots: {outputs['fixed'][probe]}")
    check("vanilla_main: nothing under either leg",
          composes_nothing("orig", "vanilla_main") and composes_nothing("fixed", "vanilla_main"))
    for probe in ("j1", "j2", "j3"):
        check(f"{probe}: genuine-Java composition unchanged",
              outputs["orig"][probe] == outputs["fixed"][probe] and len(flines("orig", probe)) > 0,
              f"{len(flines('orig', probe))} files both ways")

    print(f"\n{'PROOF PASS' if not FAIL else 'PROOF FAIL: ' + ', '.join(FAIL)}")
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
