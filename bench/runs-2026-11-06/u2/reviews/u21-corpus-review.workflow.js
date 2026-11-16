export const meta = {
  name: 'u21-corpus-review',
  description: 'Review the c-speed U2.1 corpus diff (core.vs, jit_wasm.vs, wasm/backend.vs) for defects before the link',
  whenToUse: 'Before linking a pair whose corpus edits were developed in a dev session',
  phases: [
    { title: 'Find', detail: 'one reviewer per area of the diff' },
    { title: 'Verify', detail: 'two independent skeptics per finding' },
  ],
}

const COMMON = `
You are reviewing the c-speed U2.1 corpus changes in the ValueScript repo at /home/user/atom.broker (branch claude/vs-1brc-o4c,
HEAD has the changes; the BASE is commit 1bffceb9a, the last installed pair). Compare with:
  git -C /home/user/atom.broker diff 1bffceb9a HEAD -- vs/src/vs/core.vs   (and jit_wasm.vs, wasm/backend.vs, interop.vs)
  git -C /home/user/atom.broker show 1bffceb9a:vs/src/vs/core.vs            (the base text)
STRICT CONSTRAINTS: read-only static review. Do NOT run builds, mints, links, tests, wasmtime, vs-wasm-leg, THE SESSION or any
heavy job (a corpus mint is running on this box and heavy jobs run alone). Do NOT edit files, do NOT git commit/checkout/stash.
Reading files, git diff/show/log and grep/sed are fine.
Context to read as needed (do not re-read CLAUDE.md, it is already injected):
  - docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md §2.1 (the step protocol: contexts :transduce :reduce :into :run,
    Clojure completion semantics, reduced as the RDCD frame) and §2.2 (native reduce per representation)
  - vs/bench/runs-2026-11-06/u2/U2.1-CHANGES.md §1c (the corpus rows SP, NR, K7, K8, PD, U6, K3c and what gates each)
  - lane reports: vs/bench/runs-2026-11-06/u2/u2.1/core.md, core2.md, core3.md, k8.md
  - the tests that gate these rows: vs/test/vs/step_protocol_test.vs, vs/test/vs/native_reduce_test.vs (and others named in §1c)
  - vs/docs/memory-model.md §THE TALLY when a finding concerns counts / holds / frees
The compiler is a self-hosted Clojure dialect compiled to WASM: core.vs rows like (rt-call2 f a b), (frame-slot-int c 4),
(frame-slot-offset r 0), (prog-h-reduced? r) are runtime primitives; prog--name--N is the N-arity entry of clojure.core/name.
A defect is something that will (a) fail to compile or link (unknown name, arity mismatch with its definition or with a
program_runtime.vs export, a form that uses a name before its definition when that name is NEW since the base), (b) give a
different answer from Clojure 1.12's for the same expression (name the expression and both answers), (c) break the memory
rules (a value used after its last holder dropped it, a count leaked or double-dropped, a frame written after publish),
(d) make one of the gating tests red (quote the test row and trace why), or (e) regress the 1BRC fold
(vs/bench/1brc/vanilla_1brc.vs) or the xf benches. Only report defects INTRODUCED or EXPOSED by the U2.1 diff, each with
file:line at HEAD and a concrete failing input. Trace the code; do not speculate. If you find nothing real, return an empty list.
ALREADY FOUND AND FIXED at HEAD (commit c00efc375; do not re-report): R1 @@ of a reduced (prog-h-derefable? now includes
reduced); R2-R4 the runtime port's fresh vectors were built by persistent conj per element (hamt_enum, aord_enum,
sorted_enum, sx_walk, ment, pitems, k9vec3 — now linear); R5 prog-h-reduce-range / -count loops boxed every element
(now typed through (long ...)); the serial-mint forward reference of prog-h-reduce-gen (moved after its helpers);
serving-names.txt and .unresolved-callees rows of the U6-deleted names. ALREADY KNOWN, older than U2.1: the
vs.core/strict-equal? run-time trips and the java.lang.Double/def-nan macro load. The 48 tests of the unit pass on the
landed pair apart from those (see vs/bench/runs-2026-11-06/u2/U2.1-CHANGES.md §4): look for what they do NOT cover.
`

const FINDINGS = {
  type: 'object',
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          file: { type: 'string' },
          line: { type: 'integer' },
          form: { type: 'string' },
          category: { type: 'string', enum: ['compile', 'link', 'semantics', 'memory', 'test-red', 'perf'] },
          claim: { type: 'string' },
          failing_input: { type: 'string' },
          expected: { type: 'string' },
          actual: { type: 'string' },
          trace: { type: 'string' },
          confidence: { type: 'string', enum: ['high', 'medium', 'low'] },
          fix: { type: 'string' },
        },
        required: ['file', 'line', 'form', 'category', 'claim', 'failing_input', 'expected', 'actual', 'trace', 'confidence', 'fix'],
      },
    },
    reviewed: { type: 'string' },
  },
  required: ['findings', 'reviewed'],
}

const VERDICT = {
  type: 'object',
  properties: {
    refuted: { type: 'boolean' },
    introduced_by_u21: { type: 'boolean' },
    reason: { type: 'string' },
    fix: { type: 'string' },
  },
  required: ['refuted', 'introduced_by_u21', 'reason', 'fix'],
}

const AREAS = [
  { key: 'sp-run', prompt: `AREA: the step protocol's run machinery in vs/src/vs/core.vs — forms (HEAD line: name) 6549 prog-h-reduced?,
6550 prog--reduced--1, 6552 prog--unreduced--1, 6556 prog-h-pr-reduced, 6697 prog-h-hof-stages, 6710 prog-h-hof-comp,
6739 prog-h-hof-xfprep, 6758 prog-h-xf-run, 6767 prog-h-xf-fnstage-before, 6771 prog-h-xf-plain?, 6791 prog-h-hof-xfstep,
6863 prog-h-hof-xfcat, 6880 prog-h-hof-xfdone, 6904 prog-h-xf-stepfn, 6910 prog-h-xf-segfn, 6916 prog-h-xf-tuple,
6925 prog-h-hof-xfstep-t, 6965 prog-h-lzxfpull, and every caller of the forms whose arity changed (prog-h-halt-rf 3->2,
prog-h-hof-xfb3 5->4, prog-h-hof-xfb4 5->4, prog-h-hof-xfcat 5->4, prog-h-hof-xfdone 3->2, prog-h-hof-xfprep 2->3): check
every call site in core.vs passes the new arity. Check the stateful stages (take, drop, partition-all, partition-by,
dedupe, distinct, halt-when, keep-indexed, map-indexed, interpose, take-nth, cat/mapcat, a user fn stage) for completion
order and reduced propagation exactly as Clojure's.` },
  { key: 'sp-entry', prompt: `AREA: the step protocol's entry points in vs/src/vs/core.vs — forms 7002 prog--sequence--2,
7010 prog--into--3, 7022 prog-h-editable?, 7030 prog-h-into-rf, 7122 prog-h-fxrb, 7151 prog--sequence--&,
7211 prog-h-hof-xfb3, 7254 prog-h-hof-xfb4, 13204 prog--transduce--4, 13213 prog-h-transduce, 13223 prog-h-conj-rf,
13226 prog--completing--2, 13237 prog--cat--1, 13242 prog-h-halt-rf, 13255 prog--halt-when--2, plus transduce's 3-arity
and into's 2-arity / eduction if they route here. Check: (into to xf from) keeps to's meta and runs persistent! inside rf's
1-arity (the :into context), the no-init transduce arity calls (f) for init, completing's 1-arity, halt-when's answer
through into and transduce, sequence's laziness and its completion step, a reduced value from the reducing fn itself.` },
  { key: 'nr', prompt: `AREA: native reduce and the generators in vs/src/vs/core.vs — forms 1495 lazy-seq-gen, 1511 prog-h-gen-force,
1512 lazy-seq-gen-v, 6404 prog-h-gen-kind, 6409-6450 prog-h-reduce-range / -count / -iterate / prog-h-cycle-next /
prog-h-reduce-cycle / prog-h-reduce-gen, 6459 prog--reduce--3, 6494 prog--reduce--2, 6515 prog-h-kv-map?,
6522 prog-h-reduce-map, 8038 prog--reduce-kv, 8256 prog-h-i32?, 8257 prog-h-range-i32?, 8259 prog-h-range-seq,
8263 prog-h-coll-range, 8284 prog-h-lzrange, 8347 prog-h-coll-count-from, 8356 prog--iterate--2, 8371 prog--cycle--1,
16267 line-range-reduce. Check reduce/2 and reduce/3 against Clojure for each representation (empty, one element, reduced
at the first / last element, a negative or zero step range, a range crossing the i32 edge, (range) unbounded, iterate's
call count of f, cycle over an empty coll, repeat, a held range realised first, a sorted map, a map's reduce-kv), and that
a generator carrier's seq / count / class / chunked-seq? stay Clojure's. The 1BRC fold reduces (map parse-line lines)
over a LineRange or a lazy seq of chunk cells: check that path keeps working and is not slower.` },
  { key: 'misc', prompt: `AREA: the remaining U2.1 core.vs changes — forms 1168 deref, 1903 vs-seq, 2418 print-scalar,
3726 interleave-cons-of-args, 3756 interleave-append-lazy, 6076 prog-h-par-dispatch (PD: join every future of a batch
before rethrowing the first exception), 13510 prog-h-host-unseqable?, 14622 prog-h-class-name, and vs/src/vs/interop.vs's
two added lines (class-info's L.Reduced row and the class-name arm). Also the U6 deletions (99 forms deleted from core.vs
since the base: list them with the preflight parser or the diff): confirm none is still reachable — called by name from a
.vs file, named in a string passed to rt-var-find / a host table, or emitted by macros.vs / analyzer.vs / jit_wasm.vs
lowering (grep the corpus and vs/src/vs/stdlib for each deleted name, including vs.core/ qualified and string forms).
Check K3c: (str (reduced 1)), (pr-str (reduced 1)), @(reduced 1), (class (reduced 1)), (instance? clojure.lang.IDeref
(reduced 1)), (reduced? x) for every non-reduced x.` },
  { key: 'k8', prompt: `AREA: K8's emitter edits — vs/src/vs/jit_wasm.vs forms 2204 w5-why-line, 5426 w5-rung-boxed-op?,
5428 w5-rung-boxed?, 5441 w5-emit-box-rung, 5450 w5-emit-rung-boxed, 5822 w5-emit-typed-node, and
vs/src/vs/wasm/backend.vs 1263 d-box-rung, 1275 d-rung-boxed, 1982 d-emit-typed-node. Read vs/bench/runs-2026-11-06/u2/u2.1/k8.md
for the intent (a loop counter must not be boxed past 4,095 when the body calls a fn value; a local multi-arity fn must not
allocate per call). Check that every emitted wasm sequence is type-correct (i32/i64/f64 stack discipline, block types),
that the boxed value has the same identity/equality semantics as before (a box returned to the caller, stored in a
collection, compared with =, hashed), that the new arm cannot fire on a value whose representation is not the one it
assumes (a double, a BigInt, nil), and that the backend's DSL op and the jit_wasm emitter agree on operand order.` },
]

phase('Find')
const results = await pipeline(
  AREAS,
  a => agent(COMMON + '\n' + a.prompt, { label: 'find:' + a.key, phase: 'Find', schema: FINDINGS }),
  (res, a) => {
    if (!res) return []
    const fs = (res.findings || []).filter(f => f.confidence !== 'low')
    const dropped = (res.findings || []).length - fs.length
    if (dropped) log(`${a.key}: ${dropped} low-confidence finding(s) not verified (kept in the raw list)`)
    return parallel(fs.map(f => () => parallel([
      () => agent(COMMON + `\nVERIFY (correctness lens): a reviewer claims this defect. Try to REFUTE it by tracing the actual code
path at HEAD for the failing input; read every form it passes through. Default refuted=true if the trace does not show the
claimed actual answer. Also say whether the defect exists at the base (1bffceb9a) too (introduced_by_u21=false then).
CLAIM: ${JSON.stringify(f)}`, { label: 'verify-trace:' + a.key, phase: 'Verify', schema: VERDICT }),
      () => agent(COMMON + `\nVERIFY (semantics lens): a reviewer claims this defect. Try to REFUTE it: is the "expected" answer
really Clojure 1.12's (or the brief's / the gating test's), and is the claimed failing input really reachable through the
public API? Default refuted=true if uncertain. Say whether the defect exists at the base (1bffceb9a) too.
CLAIM: ${JSON.stringify(f)}`, { label: 'verify-sem:' + a.key, phase: 'Verify', schema: VERDICT }),
    ]).then(vs => ({ area: a.key, finding: f, verdicts: vs.filter(Boolean) }))))
  },
)
const all = results.flat().filter(Boolean)
const survivors = all.filter(r => r.verdicts.filter(v => v.refuted).length < 2)
return {
  survivors: survivors.map(r => ({ area: r.area, finding: r.finding, verdicts: r.verdicts })),
  refuted: all.filter(r => r.verdicts.filter(v => v.refuted).length >= 2).map(r => ({ area: r.area, claim: r.finding.claim, reasons: r.verdicts.map(v => v.reason) })),
}
