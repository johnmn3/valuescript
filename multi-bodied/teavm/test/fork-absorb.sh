#!/usr/bin/env bash
# C1: every C0 shadow in fix/ is byte-identical in the owned fork,
# and the two published-0.14.1 jar deltas are present.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
FIX="$ROOT/multi-bodied/teavm/fix"
FORK="$ROOT/multi-bodied/teavm/fork"
python3 - "$FIX" "$FORK" << 'PY'
import os, sys
fix, fork = sys.argv[1], sys.argv[2]
missing = []
differ = []
n = 0
for dp, _, fs in os.walk(fix):
    for f in fs:
        if not f.endswith(".java"):
            continue
        rel = os.path.relpath(os.path.join(dp, f), fix)
        hits = []
        for r, _, files in os.walk(fork):
            if "/build/" in r.replace("\\", "/") or r.endswith("/build"):
                continue
            cand = os.path.join(r, f)
            if f in files and cand.endswith("/" + rel):
                hits.append(cand)
        n += 1
        if len(hits) != 1:
            missing.append((rel, hits))
            continue
        a = open(os.path.join(dp, f), "rb").read()
        b = open(hits[0], "rb").read()
        # The shadow compiles against the published jar, where hppc is
        # relocated to org.teavm.hppc. The fork source uses the unrelocated
        # name. This is the only allowed difference.
        if rel == "org/teavm/backend/wasm/generate/classes/WasmGCClassGenerator.java":
            old = b"var offsets = new org.teavm.hppc.ObjectIntHashMap<String>();"
            new = b"var offsets = new ObjectIntHashMap<String>();"
            if old not in a or new not in b:
                print("HPPC relocation pair missing")
                sys.exit(1)
            a = a.replace(old, new, 1)
        if a != b:
            differ.append(rel)
print(f"shadows {n} missing {len(missing)} differ {len(differ)}")
for rel, hits in missing:
    print("MISSING", rel, hits)
for rel in differ:
    print("DIFFER", rel)
if missing or differ:
    sys.exit(1)
ver = open(os.path.join(fork, "gradle.properties"), encoding="utf-8").read()
if "teavm.project.version=0.14.1-c1\n" not in ver and "teavm.project.version=0.14.1-c1\r\n" not in ver:
    # accept the property anywhere as a full line
    if not any(line.strip() == "teavm.project.version=0.14.1-c1" for line in ver.splitlines()):
        print("VERSION not 0.14.1-c1")
        sys.exit(1)
tthread = open(os.path.join(fork, "classlib/src/main/java/org/teavm/classlib/java/lang/TThread.java"), encoding="utf-8").read()
if "if (currentThread() == this || !alive)" not in tthread:
    print("TThread jar delta missing")
    sys.exit(1)
renderer = open(os.path.join(fork, "core/src/main/java/org/teavm/backend/javascript/rendering/Renderer.java"), encoding="utf-8").read()
if 'append("()").sameLineWs().append("=>")' not in renderer:
    print("Renderer jar delta missing")
    sys.exit(1)
print("fork-absorb OK")
PY
