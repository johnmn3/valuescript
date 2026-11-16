export const meta = {
  name: 'u22-lane-plan',
  description: 'Plan c-speed U2.2: per-area lane briefs from the brief and U2.2-CHANGES at HEAD, then a dependency-ordered lane plan',
  whenToUse: 'Before implementing a multi-area c-speed unit',
  phases: [
    { title: 'Read', detail: 'one reader per U2.2 area' },
    { title: 'Plan', detail: 'merge into a dependency-ordered lane plan with file ownership' },
  ],
}

const COMMON = `
You are planning one area of c-speed unit U2.2 in the ValueScript repo at /home/user/atom.broker (branch claude/vs-1brc-o4c).
STRICT: read-only. Do NOT build, mint, link, run tests, run wasmtime, vs-wasm-leg or THE SESSION, and do NOT edit files or
run git commands that change state (git show/log/diff/grep are fine). Heavy jobs run alone on this box.
Read, in this order, only what your area needs:
  - vs/bench/runs-2026-11-06/u2/U2.2-CHANGES.md (THE FROZEN CHANGE LIST for U2.2 — your rows are named below)
  - docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md §2.4-§2.9 and §4 "U2.2" (the designs)
  - vs/bench/runs-2026-11-06/u2/U2.1-RESULT.md (what just landed, the gaps that ride U2.2, and the lessons)
  - the censuses named in U2.2-CHANGES (vs/bench/runs-2026-11-06/u2/tuple-census.tsv, lineview-census.tsv) when your rows use them
  - PLAN.md as the brief cites it (find it with: grep -rl 'PLAN.md' docs/vs-in-vs/closing-briefs | head; or ls vs/bench/runs-2026-11-0*/PLAN.md)
  - the code at HEAD (vs/src/vs/core.vs, macros.vs, analyzer.vs, jit_wasm.vs, wasm/backend.vs, kernel/wasm/program_runtime.vs,
    scripts/vs-wasm-leg, wasm-threads/transform.py): give CURRENT line numbers and form names (U2.1 moved many lines).
LESSONS FROM U2.1 that every lane brief must carry (they cost rebuilds): inside vs.core only core spellings resolve (num-long
not long, rt-ident? not identical?; a clojure.core name may name nothing there); a form that names a later definition needs a
declare ahead of it (the file-order serial mint does not resolve it), checked by vs/bench/runs-2026-11-06/u2/tools/preflight-mint.py;
a try in core.vs lowers into lifted clo-* functions (the mesh hook audit, transform.py HOOK_CALLERS); THE SESSION's dev image
runs the OLD kernel and pair, so a kernel-port or emitter change needs a probe pair; deleted names leave rows in
toolchain/serving-names.txt and .unresolved-callees.
Return a lane brief for your area: its rows (from U2.2-CHANGES §1), the exact forms/files each touches at HEAD (with line
numbers), the design in a few sentences per row (from the brief, with section refs), which other areas it depends on or
blocks, the tests it must add or pass (named in U2.2-CHANGES), which rows THE SESSION can validate per form and which need a
probe pair, the risks (concrete), what is unclear or contradicts the code (with file:line), and the first three steps a lane
would take. Measured facts only; mark anything not read as UNREAD. Be concise and specific.
`

const BRIEF = {
  type: 'object',
  properties: {
    area: { type: 'string' },
    rows: { type: 'array', items: { type: 'object', properties: {
      id: { type: 'string' }, files_forms: { type: 'string' }, design: { type: 'string' }, test: { type: 'string' },
      validate_in: { type: 'string', enum: ['session', 'probe-pair', 'both', 'static'] },
    }, required: ['id', 'files_forms', 'design', 'test', 'validate_in'] } },
    depends_on: { type: 'array', items: { type: 'string' } },
    blocks: { type: 'array', items: { type: 'string' } },
    files_owned: { type: 'array', items: { type: 'string' } },
    risks: { type: 'array', items: { type: 'string' } },
    unclear: { type: 'array', items: { type: 'string' } },
    first_steps: { type: 'array', items: { type: 'string' } },
  },
  required: ['area', 'rows', 'depends_on', 'blocks', 'files_owned', 'risks', 'unclear', 'first_steps'],
}

const AREAS = [
  { key: 'LV', prompt: 'AREA LV: the line view — rows LV, SPL (core.vs) and LVp (program_runtime.vs), every site of u2/lineview-census.tsv (115 native arm / 12 promote). Include how the line view relates to Unit 1\'s LineRange (line-range-* in core.vs, K4p in the port).' },
  { key: 'TUP', prompt: 'AREA TUP: the tuple — rows TUP (program_runtime.vs), TUPc (core.vs), DOOR (rt-long?, the STRING_LEAF row), HINT (macros.vs :tag hints, -leg-* helpers), every site of u2/tuple-census.tsv (60 tuple arm / 14 promote); U2.1\'s K6a (sstruct code 5, struct_alloc flags) and the sstruct-tuple rig\'s RED row (sst_alloc_t takes no flags operand). Also whether a MapEntry could ride the tuple (U2.1-RESULT §5 map rows).' },
  { key: 'F4', prompt: 'AREA F4: byte windows — rows F4 (program_runtime.vs bw_root: WINDOW PHI, SWAR scans masked to the valid length, the nil index, the scoped slow arm, rt-text-ascii-base) and OP68 (op 68 rt-addr; int? of a guarded parameter folds to true; VS_F5_TRACE); test bytewin_test.' },
  { key: 'CF', prompt: 'AREA CF: the canonical form — rows CF (analyzer.vs auto-walk-has?, f1-on?; macros.vs auto-walk-fold: every reduce-shaped spelling to (rt-reduce CTX SRC XF RF INIT)), ARM (the source-arm table: byte window, indexed, range, cursor walk; the door test), ST (the stage set incl. stateful stages and mapcat), HOOK (the ->> hook; delete -estimate-seed-size and auto-par>>).' },
  { key: 'F5', prompt: 'AREA F5: the PSCR aggregation — rows F5a (macros.vs agg-walk-form: P1/P2 recognition, tier 2 inline, tier 1 helper call inside the fused arm only, var checks, no-fuse marks) and F5p (program_runtime.vs vs.ThreadUnsafePscr/* with the FRAME check, pscr_promote with the order replay, the frame layout leaving U2.4\'s fixed-offset window — filewindow review B1), plus transform.py image_globals never adopting a ThreadUnsafe_ global (filewindow B7). U2.1 added the ThreadUnsafe_THW_PSCR_* globals (thread_word.vs) and the PSCR backstops (tally.vs, eve.vs) — read what exists. Test pscr_agg_test and the mesh run.' },
  { key: 'F6', prompt: 'AREA F6: fold and split — rows F6a (S1-S4 recognition: F5\'s per-key monoid proof, the range-lattice proof, the early-stop exclusion, var identity for add-row/parse-line/parse-tenths/fold-chunk/merge-stats), F6c (core.vs split per splittable source; the recipe column on descriptor kinds; prog-h-xf-par-safe?; run-time K from W and n, decision (g2); fold with eve\'s three arities; par-xf-apply), FWD (the def-elision proof, VS_F6_FWD). Tests fold_par_test, def_elision_world_test; check-scaling >= 1.6.' },
  { key: 'EMIT', prompt: 'AREA EMIT: the emitter/IR rows — F2 (sr_root and its emitter consumers: [name t] scalar-replaced; test sra_tuple_test), F3e (the unique-slot pass, IR half; Unit 1 landed the emitter half w5-rung-undemote-key), F3r\' (jit_wasm.vs range proof: the loop-carried cursor/accumulator rule; bench_mmap_plain <= 1.10 x bench_mmap worker ms, today 1.21), WHY (w5-why-def-set! / uni-self-name-off: why lines name the def; K8\'s drafted patch vs/bench/runs-2026-11-06/u2/u2.1/k8/patches/why-e4_frames-1b.patch and U2.1-RESULT). Note U2.1 changed w5-why-line and the launcher\'s windowed receipts (scripts/vs-wasm-leg compile_windowed).' },
  { key: 'TOOL', prompt: 'AREA TOOL: tooling and docs — vs/scripts/vs-wasm-leg GUEST_SWITCHES gaining VS_F2 VS_F4 VS_F5 VS_F5_TRACE VS_TUPLE VS_STAB_VEC VS_LINEVIEW VS_F6 VS_F6_FWD and the cache key\'s switches line, --print-argv compile and --self-test case 1; transform.py image_globals (no ThreadUnsafe_ adoption, with a fixture); the ledgers (eve FORMAT.md code 5 / seqkind 4 and 5 / +257 / scratch header / line-view typekey; vs/docs/memory-model.md rule 12 boxed-Long handle with Q1 quoted; docs/semantics.md parallel dispatch; L06-auto-parallel.md superseded by Q4). Also the build steps of U2.2-CHANGES §2 (three probe pairs): what a probe pair is in this tree (procedure.md) and how the U2.1 drivers (vs/bench/runs-2026-11-06/u2/u2.1/*.sh and the scratchpad pair.sh logic described in U2.1-RESULT) would be reused.' },
]

phase('Read')
const briefs = await parallel(AREAS.map(a => () => agent(COMMON + '\n' + a.prompt, { label: 'read:' + a.key, phase: 'Read', schema: BRIEF })))
const got = briefs.filter(Boolean)
log(`${got.length}/${AREAS.length} area briefs`)

phase('Plan')
const plan = await agent(`You are the integrator's planner for c-speed U2.2 in /home/user/atom.broker (read-only; no builds,
no edits). Below are ${got.length} area briefs (JSON) from readers who read U2.2-CHANGES.md, the brief and the code at HEAD.
Produce ONE lane plan in Markdown, concise, for an integrator who will dispatch implementation agents:
1. The lanes (merge or split areas so each lane owns a disjoint set of files/forms — two lanes must never edit the same
   form; name the forms each lane owns), each with its rows, done-when (its named tests / rigs), and validate_in (session vs
   probe pair).
2. The dependency order and the probe pairs: map rows to U2.2-CHANGES §2's probe pair 1 / 2 / 3, and which lanes can run
   in parallel in each wave.
3. The cross-lane contracts (names, kinds, typekeys, export signatures one lane defines and another consumes) — write each
   contract once, with its owner.
4. The risks that change the plan, and every 'unclear' item that needs the integrator's decision before a lane starts
   (with the file:line evidence).
5. What U2.1's gaps ride where (U2.1-RESULT §5: the map rows / MapEntry tuple, sst_alloc_t flags, etc.).
Keep U2.1's lessons as a short checklist every lane brief must include.
AREA BRIEFS:
${JSON.stringify(got)}`, { label: 'plan', phase: 'Plan' })
return { plan, briefs: got }
