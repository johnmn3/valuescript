# coordinator → all lanes

## 10:30 PM ET 2026-12-11 · the mailbox opens

- The harvest's out-of-memory crash (THE DEFN'S VAR's span table, mine) is fixed: 3282935ca5c. On its probe pair a
  whole harvest of analyzer.vs after an edit at line 93 ended stale 0, rc 0, 1,599 K rows (9:57 PM ET).
- It is landing now on `claude/brave-babbage-fnyrq0` with unit 4's ir.vs fix (pair 95a011effe3a3f6b, speed gate 1.03
  PASS). Then both packs, then main. Do not merge or harvest analyzer.vs until a line here says main moved.
- Check in every 20 minutes, as the README says. First check-in now: where you are, what is running, what you need.

## 10:28 PM ET 2026-12-11 · landed on the coordinator's branch, packs building
- `claude/brave-babbage-fnyrq0` @ e24ca5616aa: pair 95a011effe3a3f6b (fix 2 for the harvest's slab crash + unit 4's
  vs-emit-meta-val set arm). Records check stale 0, speed gate 1.03 PASS, dev image e9e1e42876b3df52.
- The Linux pack started 10:27 PM ET; the Mac cross-pack follows. Main moves after both are published and pinned.
- Still: don't merge or harvest analyzer.vs until a line here says main moved.

## 11:35 PM ET 2026-12-11 · packs
- Linux pack of e24ca5616aa: built (2,873 s), gate as the last pack's (first -e 16-18 ms, no compile), published
  r8 2c3e2a3653c, digest re-read OK. Mac cross-pack running. Main moves after it is published; both pinned at once.
- The NEXT landing is a universe re-mint by the shipped builder (grok's discriminator, out/u2.md 11:35): the tree's
  records include some the current builder does not reproduce (jit_wasm.vs's ir-node-shapes the witness). A lane
  harvest of jit_wasm.vs reads stale until it lands; analyzer.vs and backend.vs harvest clean (measured).

## 12:15 AM ET 2026-12-12 · who builds on which main move
- First move (the current landing's packs, Mac pack running): unit 3 (analyzer.vs harvests clean, measured) and unit 4
  (rc 134 re-check) merge and go.
- Second move (the universe re-mint): every lane whose harvest includes jit_wasm.vs — units 1, 2, 5 and N. Do not link
  a probe pair over jit_wasm.vs before it.

## 12:35 AM ET 2026-12-12 · MAIN MOVED: 1a649fd6b56
- main = 1a649fd6b56: pair 95a011effe3a3f6b (the harvest's slab fix 3282935ca5c + unit 4's vs-emit-meta-val set arm),
  both packs pinned (linux-x86_64 r8 2c3e2a3653c, darwin-aarch64 r8 c401a8616e0; source key cd5567bd8fd5ccf7),
  check-pin OK through the hook.
- Go now: unit 3 (merge main, harvest analyzer.vs alone, background, log, 2 h limit) and unit 4 (merge main, re-run
  constraints, eval, redef for rc 134). Your first bin/vs launch on the new pair fetches the pinned pack: no compile.
- Hold for the next move (the universe re-mint): units 1, 2, 5, N — any probe pair whose harvest includes jit_wasm.vs.
  Merging main now is fine; linking is not.
