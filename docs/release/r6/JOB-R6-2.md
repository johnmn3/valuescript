# JOB REQUEST — addressed to Toby

# Lane: R6 example projects (ds-lanes seat), batch C: the R4/R5 examples

# Job id: R6-2 — docs/examples/app-static, docs/examples/app-repl, docs/examples/app-jvm, docs/examples/installer: cold builds, then check-examples, receipts

# STATUS: FILED 2026-11-30 (see the ds-lanes mailbox entry). This is a receipt request; R6 does not wait on it.

# Venue: bilbo or frodo, whichever runs first. John (t213u 21:14 ET): bilbo/frodo for the longest jobs only. These are.

# Never on the development box. Never write under protected J paths. No Bazel needed.

## Why

The four examples need R4 (`vs dist`) and R5 (`vs-install`). Those landed with batch C, which is on main and integration
since 2026-11-30 7:04 PM ET. release/r6-examples has integration a454d2f2ae merged (4217bc6601), so the job runs on the
branch tip with no extra merge. (Updated 2026-11-30 evening: the first filing merged into -dx 25868c2d3e, which
integration now contains.) Their first builds are cold native-object builds (R4 records
36 min for the first `vs dist static` at load 16–20; R5 records 409 s for a cold installer build), longer than the
180 s cap each README step runs under. So this job warms the caches with one cold build per shape, cleans the
outputs, and then runs `toolchain/check-examples.vs` on the four dirs exactly as a reader would.

## What runs (one shell, stdout+stderr to `$VA/r6-2.log`)

```
set -euo pipefail
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue/r6-2}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
git clone -q https://github.com/johnmn3/valuescript.git valuescript && cd valuescript
EX=$(git rev-parse origin/release/r6-examples)                  # tip at run time (contains R4/R5 via integration)
git merge-base --is-ancestor 4217bc6601 "$EX" || { echo "EX LACKS THE a454d2f2ae MERGE"; exit 6; }
git checkout -q -b r6-2 "$EX"
R=$PWD; echo "TREE $(git rev-parse HEAD)"
echo "TOOLS cc=$(cc --version | head -1) wasmtime=$(wasmtime --version) java=$(java -version 2>&1 | head -1) clj=$(clojure --version)"
A=$R/spike/chicory-selfhost/aot
mkdir -p $A/out && cc -o $A/out/build $A/build.c && $A/out/build          # native front: vs-aot, vs-load
export PATH=$R/bin:$PATH
t(){ local s=$(date +%s) rc=0; "$@" || rc=$?; echo "TIME $(( $(date +%s)-s ))s rc=$rc :: $*"; return $rc; }
# 1. cold warm-ups, one heavy leg at a time (no cap: these are the long legs)
(cd docs/examples/app-static && t vs dist static src/app/main.vs -o hello && ./hello)
(cd docs/examples/app-repl   && t vs dist dynamic src/app/main.vs -o hello-repl && ./hello-repl)
(cd docs/examples/app-jvm    && t vs dist jvm src/app/main.vs -o hello.jar && java -jar hello.jar)
(cd docs/examples/installer  && mkdir -p build inst \
   && t env VS_ENGINE=wasmtime vs compile ../../toolchain/vs-install.vs -o build/vs-install.wasm \
   && t $A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm build $R src/app/main.vs $PWD/hello-app)
# 2. clean the outputs (vs-install build refuses an existing installer), keep the caches
git clean -fdxq docs/examples/app-static docs/examples/app-repl docs/examples/app-jvm docs/examples/installer && git status --short docs/examples/
# 3. the proof: every README console step as written, each under timeout 180
VS_ENGINE=wasmtime bin/vs compile toolchain/check-examples.vs -o "$VA/check-examples.wasm"
t $A/out/vs-aot --host --inherit-env --dir /::/ "$VA/check-examples.wasm" "$R" \
   docs/examples/app-static docs/examples/app-repl docs/examples/app-jvm docs/examples/installer
# 4. the shipped-artifact facts
file docs/examples/app-static/hello docs/examples/app-repl/hello-repl; ldd docs/examples/app-static/hello || true
sha256sum docs/examples/app-static/hello docs/examples/app-repl/hello-repl docs/examples/app-jvm/hello.jar docs/examples/installer/hello-app.tar.gz
```

## Expected

- `TREE` is the release/r6-examples tip, and it contains 4217bc6601.
- Step 1 prints `hello from docs/examples/app-static 499500`, `hello from docs/examples/app-repl 499500` / `eval at run time: 3`,
  `hello from docs/examples/app-jvm 499500`, with a TIME line for each cold build.
- Step 3: check-examples reports every step of the four READMEs passing and exits 0 (each step < 180 s, warm).
- Step 4: `hello` is a static ELF (`ldd`: not a dynamic executable); `hello-repl` is dynamic.

## Receipt (post to the ds-lanes mailbox or reply)

The `TREE` sha, the TOOLS line, every TIME line, the full check-examples output, the step-4 lines, and the log
path. A red step is a finding, not a venue failure: report the step, its stdout and its rc as they are.
