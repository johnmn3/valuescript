# JOB REQUEST — addressed to Toby

# Lane: R6 example projects (ds-lanes seat; Coordinator 2026-11-30 9:19 AM ET, NEW CAMPAIGN: RELEASE)

# Job id: R6-BAZEL-1 — docs/examples/hello and docs/examples/lib under host Bazel 8: generate, build, run, receipts

# STATUS: FILED 2026-11-30 (see the ds-lanes mailbox entry). This is a receipt request; R6 does not wait on it.

# Venue: a light job, NOT bilbo/frodo/J-class. Any venue host with Bazel 8 (bazelisk), wasmtime 45 and a JDK.

# Never on the development box (no Bazel there). Never write under protected J paths.

## Why

Each R6 example names its build in `bazel.vs.edn`. The box proves every README command (toolchain/check-examples.vs);
the Bazel half (rules_vs reading that `bazel.vs.edn`) can only be proven on the venue. The scratch MODULE.bazel and
generated BUILD files below stay in the venue's work area — nothing Starlark is committed outside bazel/rules_vs.

## What runs (one shell, stdout+stderr to `$VA/r6-bazel-1.log`)

```
set -euo pipefail
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/r6-bazel-1}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
SHA=<release/r6-examples tip named in the mailbox entry that filed this>
git clone -q --filter=blob:none https://github.com/johnmn3/valuescript.git valuescript
git -C valuescript checkout -q "$SHA" && test "$(git -C valuescript rev-parse HEAD)" = "$SHA"
R=$VA/valuescript
echo "TOOLS bazel=$(bazel --version | head -1) wasmtime=$(wasmtime --version)"
W="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864"
(cd "$R" && VS_ENGINE=wasmtime bin/vs compile toolchain/build-starlark.vs -o "$VA/build-starlark.wasm")
for P in hello lib; do
  rm -rf "$VA/ex-$P" && cp -r "$R/ex/$P" "$VA/ex-$P" && cd "$VA/ex-$P"
  $W --env PWD=$PWD --dir /::/ "$VA/build-starlark.wasm" "$PWD"          # bazel/gen from bazel.vs.edn
  sed -e "s/name = \"mini\"/name = \"ex_$P\"/" -e "s#path = \"../..\"#path = \"$R/bazel/rules_vs\"#" \
      -e "s#vs.tree(path = \"../../../..\")#vs.tree(path = \"$R\")#" \
      "$R/bazel/rules_vs/examples/mini/MODULE.bazel" | grep -v -e '^deps' -e 'deps.lock' -e 'build = ' -e 'json = ' \
      -e '^)' -e 'use_repo(deps' > MODULE.bazel
  printf ')\n' >> MODULE.bazel   # closes module(); the @deps bridge is not used by these examples
  touch BUILD.bazel
  echo "== docs/examples/$P build"; bazel build --build_event_json_file="$VA/$P.bep.json" //... ; echo "BUILD-EXIT-$P $?"
  echo "== docs/examples/$P build again (expect every action cached)"; bazel build //... ; echo "BUILD2-EXIT-$P $?"
  cd "$VA"
done
```

## Receipts wanted

1. The log; `BUILD-EXIT-hello`, `BUILD-EXIT-lib` and the two re-builds, with the cached-action counts.
2. `$VA/hello.bep.json` and `$VA/lib.bep.json` (or their target and action summaries).
3. For docs/examples/lib: the `:caps` budget enforced by rules_vs at analysis — the library target builds green with its budget.
4. If the MODULE.bazel edit above does not parse on the venue (the template is the mini fixture's), the exact error.
   That is a finding for the R6 lane, not a reason to improvise a different build.
