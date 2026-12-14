# U2 discriminator, 2026-12-11 ET (out/u2.md, 10:45 PM ET)

Worktree `/workspace/u2-disc` at `origin/claude/brave-babbage-fnyrq0` = `e24ca5616a`, pair sha256 `95a011effe3a3f6b`, no edits.
Run alone under `flock /workspace/bigjob.lock` (locked 11:02:08 PM ET, after k6-um's --land).

- `bin/vs build --plan`: `VS-BUILD stale set: 0 records in 0 files` (11:11:41 PM ET). This was the first launch, with the native compile and the REPL start (317 s), 9.5 min in all.
- `.work/vs-build/session-start.wasm` was absent; `bin/vs compile toolchain/session-start.vs -o .work/vs-build/session-start.wasm` rc 0 (11:13:57 PM ET).
- Each file: `src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ .work/vs-build/session-start.wasm --root $PWD/.work/layout --work /tmp/u2-disc-<file> harvest $PWD/.work/layout/vs/src/vs/<file>=src/vs/<file>`

| file | RECORDS-WRITE | HARVEST | `git status --short records/ \| wc -l` |
| --- | --- | --- | --- |
| jit_wasm.vs (11:13:57–11:18:33 PM ET, rc 1) | units 1333 · records changed 39 · diverged 1 | src/vs/jit_wasm.vs · minter 95a011effe3a3f6b · stale 39 doubled 0 | 1567 |
| wasm/backend.vs (11:18:34–11:20:52 PM ET, rc 0) | units 295 · records changed 146 · diverged 0 | src/vs/wasm/backend.vs · minter 95a011effe3a3f6b · stale 0 | 1180 |

The diverged record: `RECORDS-DIVERGED vs.jit-wasm/ir-node-shapes: span and dependencies unchanged, output changed — the emitters differ`.
All 39 jit_wasm records are stale with "minted by 95a011effe3a3f6b, which diverged from the tree's builder of record fcd4192b7ff4b5b6 (shown by
vs.jit-wasm/ir-node-shapes …)". These are the 39 jit_wasm records of the lane build's 92 unexpected: wfr-module-for,
wmf-functypes, wclo-*, w5-code-begin(-wide), w5-module-for, w5-rng-*, w5-loop-rngs, w5-emit-call-pred, wuni-code-begin,
w6-collect-pairs, w6-module-for, w7i-wu-reduce, w7i-wu-predcall, ir-node-shapes and w9e-wu-map-*.

Reading (out/u2.md's rule): the unedited files change, so the builder diverges from fcd4192b. It is not the lane's edits,
and the bisect is not run. Both harvests were restored (`git checkout -- records/ && git clean -fq -- records/`); the worktree is clean.
