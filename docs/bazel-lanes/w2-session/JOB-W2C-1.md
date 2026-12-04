# JOB REQUEST — addressed to Toby

# Lane: W2-C session (ds-lanes seat), DL-10: the after-landing steps of select-keys 6360ca7b32

# Job id: W2C-1 — the moved select_keys_keyseq_test before and after 6360ca7b32, repl_build_test, regeneration, gen-fresh x2

# STATUS: FILED 2026-11-30 (see the ds-lanes mailbox entry). This is a receipt request, not a blocker.

# Venue: bilbo or frodo, whichever runs first. John (t213u 21:14 ET): bilbo/frodo for the longest jobs only. These are (two pair relinks).

# Never on the development box. Never write under protected J paths. No Bazel needed.

## Why

6360ca7b32 (core: `select-keys` walks any seqable keyseq, so a set selects its keys) is in integration since batch A
(087cff5c24). claude/bazel-w2-session @ 0e4eb3d9df fast-forwards to 087cff5c24 and does the two after-landing steps:
`test/xfail/collections/select_keys_keyseq_test.vs` → `test/vs/`, and `vs.toolchain.repl-build`'s `edit-of` goes back to
`(select-keys ds seeds)` (the workaround built that map by hand because a set keyseq selected nothing). Nothing was
compiled on the box (load).

Two facts the receipt has to settle:

- **The shipped pair predates 6360ca7b32.** `src/vs/kernel/wasm/valuescript-core.wasm` was last relinked at be02501046,
  before 6360ca7b32 reached integration. A compiled program links over that template, so on the stock tree the moved test
  is expected to be red (6/3, the three set rows), and `edit-of` with the workaround removed gets `{}`. The test is green
  only on a pair linked from the records (the W2-C probe relink 58230764d733f3bd gave 9/0;
  docs/bazel-lanes/w2-session/RELINK-RECEIPT.md). **So the proof is: with the workaround absent, the test fails before
  6360ca7b32 and passes after it, each on a pair relinked from that tree's records.**
- **bazel/gen/keys.edn is stale on 0e4eb3d9df.** It keys repl_build.vs's source, so gen-fresh is red until the producer
  regenerates it. The job regenerates it and pushes the result to OUR branch.

The relinks use `vs build --link --land` inside the venue's throwaway clones only. `--land` installs into that clone's
src/vs/kernel/wasm, which is never committed or pushed. Nothing here pushes main, integration
(`claude/zealous-lamport-t99phl`) or `bazel-grok/jolt-clj-body-release-2-dx`.

## What runs (one shell, stdout+stderr to `$VA/w2c-1.log`)

```
set -euo pipefail
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue/w2c-1}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
URL=https://github.com/johnmn3/valuescript.git
W="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864"
t(){ local s=$(date +%s) rc=0; "$@" || rc=$?; echo "TIME $(( $(date +%s)-s ))s rc=$rc :: $*"; return $rc; }
# Compile one test and run it; the test wasm exits 0 even when tests fail, so print its "N passed, M failed" line.
T(){ local r=$1 name=$2; { (cd "$r" && VS_ENGINE=wasmtime bin/vs compile test/vs/$name.vs -o "$VA/$3-$name.wasm") \
     && (cd "$r" && $W --env PWD=$r --dir /::/ "$VA/$3-$name.wasm") | tee "$VA/$3-$name.out" | tail -3; \
     echo "RESULT $3 $name: $(grep -Eo '[0-9]+ passed, [0-9]+ failed' "$VA/$3-$name.out" | tail -1)"; } || echo "RESULT $3 $name: COMPILE OR RUN FAILED (rc $?)"; }
git clone -q $URL tip && cd tip
TIP=$(git rev-parse origin/claude/bazel-w2-session)                  # 0e4eb3d9df or newer
git checkout -q -B w2c-1 "$TIP"
git merge-base --is-ancestor 6360ca7b32 HEAD && echo "6360ca7b32 contained"
R=$PWD; echo "TIP $TIP"; echo "TOOLS wasmtime=$(wasmtime --version) cc=$(cc --version | head -1)"
# 1. regenerate at the producer, gen-fresh x2
for X in build-starlark build-gen check-build-gen-fresh; do t env VS_ENGINE=wasmtime bin/vs compile toolchain/$X.vs -o "$VA/$X.wasm"; done
t $W --env PWD=$R --dir /::/ "$VA/build-gen.wasm" "$R"
t $W --env PWD=$R --dir /::/ "$VA/build-starlark.wasm" "$R"
git add -A bazel/gen && git add -u build/targets.edn; git status --short
t $W --env PWD=$R --dir /::/ "$VA/check-build-gen-fresh.wasm" "$R"
t $W --env PWD=$R --dir /::/ "$VA/check-build-gen-fresh.wasm" "$R"
git -c user.name=ds-lanes-venue -c user.email=ds-lanes@venue.local commit -q -m "W2-C: bazel/gen regenerated at the producer after the repl_build edit-of revert (JOB-W2C-1; gen-fresh PASS x2)" || echo "NOTHING TO REGENERATE"
GEN=$(git rev-parse HEAD)
git push -q origin "$GEN:refs/heads/claude/bazel-w2-session" && git ls-remote origin refs/heads/claude/bazel-w2-session \
  || { git bundle create "$VA/w2c-1-gen.bundle" "$TIP..w2c-1"; sha256sum "$VA/w2c-1-gen.bundle"; }   # fast-forward only, never --force
# 2. STOCK: the tip on the shipped pair, as committed (expected 6/3 while the pair predates 6360ca7b32)
T "$R" select_keys_keyseq_test stock; T "$R" repl_build_test stock
# 3. AFTER: a throwaway clone of the tip, pair relinked from its records (--land into the clone only)
git clone -q "$R" "$VA/after" && cd "$VA/after"
t bin/vs build . --link --land
sha256sum src/vs/kernel/wasm/valuescript.wasm src/vs/kernel/wasm/valuescript-core.wasm
T "$VA/after" select_keys_keyseq_test after; T "$VA/after" repl_build_test after
# 4. BEFORE: 6360ca7b32^ with the same two after-landing edits (moved test, workaround absent), relinked the same way
git clone -q "$R" "$VA/before" && cd "$VA/before" && git checkout -q 6360ca7b32^
git show "$TIP:test/vs/select_keys_keyseq_test.vs" > test/vs/select_keys_keyseq_test.vs
perl -0pi -e 's|\(into \{\} \(map \(fn \[id\] \[id \(get ds id\)\]\) seeds\)\)\)\)\)|(select-keys ds seeds))))|' src/vs/toolchain/repl_build.vs
grep -c "(select-keys ds seeds)" src/vs/toolchain/repl_build.vs        # 1 = the workaround is absent here too
t bin/vs build . --link --land
T "$VA/before" select_keys_keyseq_test before; T "$VA/before" repl_build_test before
grep RESULT "$VA/w2c-1.log" || true
```

(`git clone "$R"` copies the committed tree only; each relink starts from that clone's records. If the BEFORE tree's
repl_build.vs has no `edit-of` workaround to revert, the grep prints 0: report it, and the select-keys rows decide alone.)

## Expected

- `6360ca7b32 contained`; gen-fresh PASS x2 after regeneration; the push moves claude/bazel-w2-session forward (or a bundle).
- STOCK: select_keys_keyseq_test **6 passed, 3 failed** if the shipped pair still predates 6360ca7b32 (9/0 would mean the
  pair already carries it; report which).
- AFTER: select_keys_keyseq_test **9 passed, 0 failed**; repl_build_test all passing (report N/0).
- BEFORE: select_keys_keyseq_test **6 passed, 3 failed** (the three set rows); repl_build_test reported as it is
  (with the workaround absent, edit-of's per-unit digests come back `{}`).
- The required result is BEFORE red and AFTER green. STOCK red means W2-C must not land on its own: it needs the pair
  relink (`vs build --link --land` by the landing seat), and select_keys_keyseq_test goes in that landing's `--tests`.

## Receipt (post to the ds-lanes mailbox or reply)

TIP, GEN (or bundle), the TOOLS line, every TIME line, the gen-fresh outputs, the two relinked pair sha256 lines, every
RESULT line with the test outputs, and the log path. A red step is a finding, not a venue failure.
