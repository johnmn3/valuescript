# vs -e on main: the follow-up (bazel-grok/jolt-clj-body-c-followup, cut from main 20bed3a361)

Provenance: John 7:06 PM ET, 2026-11-30 (his Mac, `time bin/vs -e "(+ 1 2 3)"`: 2.649 s then 2.306 s, 2.03 s user
both times); John 1:58 PM ET ("That should be ms. We're not caching our compilation correctly"); coordinator 7:04 PM
ET (two follow-ups) and 7:06 PM ET (the gate: a fresh clone, no aot/out, no prior cache, the SECOND `bin/vs -e` ≤ 50 ms;
do not edit scripts/vs-wasm-leg; a needed leg line is stopped and named, not applied).

## What a fresh clone runs (configuration a: no native front)

`bin/vs` execs `src/engine/aot/out/vs` only when it is built; a fresh clone has no `aot/out`, so every
`bin/vs -e` is `bash scripts/vs-wasm-leg --cli -e …`: `cli_eval_form` → `run_eval_file_bb` → `run_program … eval`,
which writes eval_source's text into a fresh `mktemp -d` scratch, runs `compile_here` on it (the in-process link through
valuescript.wasm), runs the linked module on wasmtime, and removes the scratch on exit. Nothing on that path reads or
writes the -e entry (`<cache>/vs/run-e/<key>`): that entry is written by the native front (src/vs/main/run.vs) and read
by aot/vs.c, neither of which a fresh clone runs. `compile_here` also takes no compile cache (the leg's compile cache is
`cli_compile`'s, the `vs compile` verb), so every warm -e compiles from scratch.

MEASURED (this box, 20bed3a361, timing.txt and leg-trace-gaps.txt): fresh clone first run 142.9 s (load ~130, the
wasmtime cache cold); warm 11.9 s, 13.3 s (load ~130); warm 4.6–5.5 s real, 4.1–4.7 s user (load 12). Of a warm run
(bash -x, load ~130): compile_here 12.25 s, the module's run 0.16 s, the leg's own bash ~0.11 s. John's 2.03 s user is
this profile on a faster machine (the native front's warm -e was 0.6–0.7 s before 20f08ffcd0 and ~10 ms after).

Configuration (b), the native front built by hand, was not re-measured on main: the 7:06 PM ET correction rules out
building it (no cc on the user's path). On its path the entry is read and written as on 20f08ffcd0 (vs.c eval_fast and
run.vs eval-form-run are on main unchanged, 20f08ffcd0 is an ancestor of 20bed3a361).

## Why the posted design (mailbox 19:24 ET) cannot be built as written

The design: a hit in bin/vs (exec wasmtime on the cached module), a miss through the leg unchanged, the compiler inside
valuescript.wasm writing the linked module into the slot. The hit side is sound — MEASURED floor (timing.txt, load 12):
wasmtime on the cached linked e.wasm 55–101 ms; precompiled (`wasmtime compile` → e.cwasm, `--allow-precompiled`)
25–45 ms. The miss side cannot be done without changing the leg or the kernel:

1. The compiler cannot reach the slot. compose_argv gives the link exactly these preopens: the scratch directory at `/`,
   the artifact's directory at `/vs1`, the prelude's or src/vs/kernel/wasm at `/vs1-lib`, VS_SOURCE_DIR (the -e scratch)
   at `/vs1-src`, the user's cwd at `/vs1-cwd` — not `$XDG_CACHE_HOME` / `$HOME/.cache` — and only GUEST_SWITCHES as
   environment (no HOME, XDG_CACHE_HOME, VSROOT or PWD), so it can neither key the slot (vsroot, pwd) nor write it.
2. The compiler is valuescript.wasm, the kernel artifact (src/vs/kernel/wasm), which this lane may not change and which
   is only re-made by the pair relink from the records (byform-land), a tool this lane may not run.
3. The linked module is written into `$RUN_TMP`, which run_program's EXIT trap removes; bin/vs execs the leg and never
   sees it.

## The one leg line that would make it work (NOT applied — for John)

In scripts/vs-wasm-leg run_program, after the compile check (after line 3403, the `fi` that ends
`if [ "$rc" != 0 ] || [ ! -f "$RUN_TMP/$stem.wasm" ]; then … fi`):

    [ -z "${VS_E_SLOT:-}" ] || { cp "$RUN_TMP/$stem.wasm" "$VS_E_SLOT.$$" && mv -f "$VS_E_SLOT.$$" "$VS_E_SLOT"; } 2>/dev/null

With it, bin/vs (not frozen) does the rest: for `-e '<form>' [-q]` it keys `<cache>/vs/run-e-leg/<key>` from
`vs-e-leg-v1`, the tree, `$PWD`, the form, the artifact path (VALUESCRIPT_PATH or the shipped valuescript.wasm) and the
GUEST_SWITCHES values; on a hit (stored key text equal, stat signatures of eval-render.vs and the artifact unchanged)
it execs wasmtime on the entry's module (precompiled once to .cwasm) with `$PWD` preopened at `/` and the leg's nil-drop;
on a miss it writes the entry's key and stats, sets VS_E_SLOT and execs the leg unchanged. Limit to state with it: the
leg does not report the files a compile composed, so a form that requires a library from the cwd would key on the form
alone — bin/vs would store only forms with no ns/require/use/import/load (the rest stay on the leg every time).

## The coordinator's 7:04 PM ET follow-ups (done here)

1. Generated files regenerated at their producers (regen.txt): build-gen 553 targets → build/targets.edn;
   build-starlark 55 files (stamp 0a3c23eae922…) → bazel/gen/gen.manifest, keys.edn, src/vs/toolchain/BUILD.bazel.
   check-build-gen-fresh with the absolute root: FAIL ×4 before, PASS both halves after (checks.txt).
2. vs.c `front_key()` (batch C's content digest, unused after the merge): removed, not folded in — the per-tree layout
   already gives its two properties, and a warm -e never reads the front. Reconciling it found that the per-tree
   design's sibling adoption never fired: an adopted front's manifest is absolute and failed the sibling's
   manifest_current (read against THIS tree); a rebuilt one's is relative and failed adopt's strip check. Fixed at the
   producer (manifest_current_at, adopt reads either form and writes relative). aot/test/front-key.c's "share one
   front" check now asserts the adoption: 4/5 on 20bed3a361's vs.c, 5/5 here (front-key-test.txt).

## Checks (checks.txt, this tree)

records: definitions 18819 · stale 0 · doubled 0 · check-build-gen-fresh PASS · check-build-lock GREEN (3 lockfiles) ·
check-caps-drift RED 2 findings (docs/examples/lib greet.wasm, docs/examples/caps caps.wasm: the R6 example modules a fresh clone has not
built) — the same RED on the untouched 20bed3a361 (caps-drift-base.txt), not this branch's. main_test on the native
front and -e parity were not run: no -e code changed here, and the native front needs a cc build the 7:06 PM ET
correction rules out.
