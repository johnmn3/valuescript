# JOB REQUEST — addressed to Toby

# Lane: R6 example projects (ds-lanes seat), batch C: the R4/R5 examples

# Job id: R6-2 — ex/app-static, ex/app-repl, ex/app-jvm, ex/installer: cold builds, then check-examples, receipts

# STATUS: FILED 2026-11-30 (see the ds-lanes mailbox entry). This is a receipt request; R6 does not wait on it.

# Venue: bilbo or frodo, whichever runs first. John (t213u 21:14 ET): bilbo/frodo for the longest jobs only. These are.

# Never on the development box. Never write under protected J paths. No Bazel needed.

## Why

The four examples need R4 (`vs dist`) and R5 (`vs-install`), which are on `bazel-grok/jolt-clj-body-release-2-dx`
and land with batch C, not on `release/r6-examples` yet. Their first builds are cold native-object builds (R4 records
36 min for the first `vs dist static` at load 16–20; R5 records 409 s for a cold installer build), longer than the
180 s cap each README step runs under. So this job merges, warms the caches with one cold build per shape, cleans the
outputs, and then runs `toolchain/check-examples.vs` on the four dirs exactly as a reader would.

## What runs (one shell, stdout+stderr to `$VA/r6-2.log`)

```
set -euo pipefail
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue/r6-2}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
EX=<release/r6-examples tip named in the mailbox entry that filed this>
DX=25868c2d3e8f   # bazel-grok/jolt-clj-body-release-2-dx; resolve the full sha with rev-parse
git clone -q https://github.com/johnmn3/valuescript.git valuescript && cd valuescript
git checkout -q -b r6-2-merge "$(git rev-parse "$DX^{commit}")"
git -c user.name=venue -c user.email=venue@local merge -q --no-edit "$EX" || {
  # Known, expected: bazel/gen/gen.manifest (a generated Bazel file the examples never read) conflicts.
  # Take -dx's side for this scratch merge; nothing is pushed. Any OTHER conflicted path: STOP and report.
  test "$(git diff --name-only --diff-filter=U)" = bazel/gen/gen.manifest || { git diff --name-only --diff-filter=U; exit 4; }
  git checkout --ours bazel/gen/gen.manifest && git add bazel/gen/gen.manifest
  git -c user.name=venue -c user.email=venue@local commit -q --no-edit; }
R=$PWD; echo "MERGED $(git rev-parse HEAD) = $DX + $EX"
echo "TOOLS cc=$(cc --version | head -1) wasmtime=$(wasmtime --version) java=$(java -version 2>&1 | head -1) clj=$(clojure --version)"
A=$R/spike/chicory-selfhost/aot
mkdir -p $A/out && cc -o $A/out/build $A/build.c && $A/out/build          # native front: vs-aot, vs-load
export PATH=$R/bin:$PATH
t(){ local s=$(date +%s) rc=0; "$@" || rc=$?; echo "TIME $(( $(date +%s)-s ))s rc=$rc :: $*"; return $rc; }
# 1. cold warm-ups, one heavy leg at a time (no cap: these are the long legs)
(cd ex/app-static && t vs dist static src/app/main.vs -o hello && ./hello)
(cd ex/app-repl   && t vs dist dynamic src/app/main.vs -o hello-repl && ./hello-repl)
(cd ex/app-jvm    && t vs dist jvm src/app/main.vs -o hello.jar && java -jar hello.jar)
(cd ex/installer  && mkdir -p build inst \
   && t env VS_ENGINE=wasmtime vs compile ../../toolchain/vs-install.vs -o build/vs-install.wasm \
   && t $A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm build $R src/app/main.vs $PWD/hello-app)
# 2. clean the outputs (vs-install build refuses an existing installer), keep the caches
git clean -fdxq ex/app-static ex/app-repl ex/app-jvm ex/installer && git status --short ex/
# 3. the proof: every README console step as written, each under timeout 180
VS_ENGINE=wasmtime bin/vs compile toolchain/check-examples.vs -o "$VA/check-examples.wasm"
t $A/out/vs-aot --host --inherit-env --dir /::/ "$VA/check-examples.wasm" "$R" \
   ex/app-static ex/app-repl ex/app-jvm ex/installer
# 4. the shipped-artifact facts
file ex/app-static/hello ex/app-repl/hello-repl; ldd ex/app-static/hello || true
sha256sum ex/app-static/hello ex/app-repl/hello-repl ex/app-jvm/hello.jar ex/installer/hello-app.tar.gz
```

## Expected

- `MERGED`; the only conflict is the generated `bazel/gen/gen.manifest` (checked with `git merge-tree` on the box at
  filing), resolved to -dx's side as above.
- Step 1 prints `hello from ex/app-static 499500`, `hello from ex/app-repl 499500` / `eval at run time: 3`,
  `hello from ex/app-jvm 499500`, with a TIME line for each cold build.
- Step 3: check-examples reports every step of the four READMEs passing and exits 0 (each step < 180 s, warm).
- Step 4: `hello` is a static ELF (`ldd`: not a dynamic executable); `hello-repl` is dynamic.

## Receipt (post to the ds-lanes mailbox or reply)

The `MERGED` sha, the TOOLS line, every TIME line, the full check-examples output, the step-4 lines, and the log
path. A red step is a finding, not a venue failure: report the step, its stdout and its rc as they are.
