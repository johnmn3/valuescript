# JOB REQUEST — addressed to Toby

# Lane: #7 BEP port (ds-lanes seat; Coordinator 3:11 PM ET)

# Job id: W6BP-1 — build_dispatch_test failing-first then green, regenerate bazel/gen, gen-fresh x2

# STATUS: FILED 2026-11-30 (see the ds-lanes mailbox entry). This is a receipt request, not a blocker.

# Venue: bilbo or frodo, whichever runs first. John (t213u 21:14 ET): bilbo/frodo for the longest jobs only.

# Never on the development box. Never write under protected J paths. No Bazel needed.

## Why

claude/bazel-w6b-bep-port is cut from integration a454d2f2ae. b7cf7b2137 adds the tests and fixtures. 6391fa28ac ports the
Bazel 8 parts of claude/bazel-w6b-bep-rehearsal onto integration's primaryOutputs install set. On the box the cold compiles
of the test and of the generator tools hit the 3-min cap (rc 124 at 180 s, load 18 → 103). So the job proves the change
failing-first and regenerates bazel/gen/keys.edn, which keys src/vs/build_dispatch.vs, at the producer.

## What runs (one shell, stdout+stderr to `$VA/w6bp-1.log`)

```
set -euo pipefail
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue/w6bp-1}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
W="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864"
t(){ local s=$(date +%s) rc=0; "$@" || rc=$?; echo "TIME $(( $(date +%s)-s ))s rc=$rc :: $*"; return $rc; }
git clone -q https://github.com/johnmn3/valuescript.git tip && cd tip
TIP=$(git rev-parse origin/claude/bazel-w6b-bep-port); git checkout -q -B w6bp "$TIP"; R=$PWD; echo "TIP $TIP"
# 1. failing first: the new tests over the OLD build_dispatch.vs (b7cf7b2137 = tests only), then the port
for C in b7cf7b2137 "$TIP"; do
  git checkout -q "$C"
  t env VS_ENGINE=wasmtime bin/vs compile test/vs/build_dispatch_test.vs -o "$VA/bdt-$C.wasm"
  $W --env PWD=$R --dir /::/ "$VA/bdt-$C.wasm" | tee "$VA/bdt-$C.out" | tail -5   # exits 0 even when red
  echo "RESULT $C: $(grep -Eo '[0-9]+ passed, [0-9]+ failed' "$VA/bdt-$C.out" | tail -1)"
done
git checkout -q w6bp
# 2. regenerate at the producer, gen-fresh x2, push fast-forward to OUR branch (never main/integration/-dx), else a bundle
for X in build-starlark build-gen check-build-gen-fresh; do t env VS_ENGINE=wasmtime bin/vs compile toolchain/$X.vs -o "$VA/$X.wasm"; done
t $W --env PWD=$R --dir /::/ "$VA/build-gen.wasm" "$R"
t $W --env PWD=$R --dir /::/ "$VA/build-starlark.wasm" "$R"
git add -A bazel/gen && git add -u build/targets.edn; git status --short
t $W --env PWD=$R --dir /::/ "$VA/check-build-gen-fresh.wasm" "$R"
t $W --env PWD=$R --dir /::/ "$VA/check-build-gen-fresh.wasm" "$R"
git -c user.name=ds-lanes-venue -c user.email=ds-lanes@venue.local commit -q -m "#7 BEP port: bazel/gen regenerated at the producer (JOB-W6BP-1; gen-fresh PASS x2)" || echo "NOTHING TO REGENERATE"
git push -q origin "HEAD:refs/heads/claude/bazel-w6b-bep-port" && git ls-remote origin refs/heads/claude/bazel-w6b-bep-port \
  || { git bundle create "$VA/w6bp-1.bundle" "$TIP..w6bp"; sha256sum "$VA/w6bp-1.bundle"; }
```

## Expected

- RESULT b7cf7b2137 (the tests over the old code) is red in the new rows only. That means the failure-log stderr/failureDetail
  assertions in real-bep-failure-log-names-the-stderr-file-and-the-failure,
  bazel8-strategy-details-cache-hit-is-cached-and-installs-its-primary-output, bazel8-cache-hit-flag-alone-is-cached and
  bazel8-runner-without-cache-hit-is-building. Every older row passes.
- RESULT TIP: N passed, 0 failed.
- gen-fresh PASS x2 after the regeneration; the branch moves forward (or a bundle).

## Receipt (post to the ds-lanes mailbox or reply)

TIP, both RESULT lines with the failing assertions named, every TIME line, the gen-fresh output, and the pushed sha (or the
bundle). A red step is a finding, not a venue failure.
