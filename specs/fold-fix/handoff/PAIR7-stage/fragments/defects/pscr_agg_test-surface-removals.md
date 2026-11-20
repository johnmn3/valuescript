# pscr_agg_test — the two port-surface deftests (DEFECTS lane, item 3a)

Verdict: TEST-WRONG (stale surface). Evidence: lanes/DEFECTS/STATUS.md item 3a.

Remove from vs/test/vs/pscr_agg_test.vs:

1. `collision-kept-separate` — calls (vs.ThreadUnsafePscr/hash-key …),
   (…/probe-and-update! …), (…/commit! tab slot h) and (…/promote tab). On the
   shipped port (program_runtime.vs exports; macros.vs emission header over
   -agg-pscr): no hash-key row exists at any arity (the hash is computed inside
   `probe`), no probe-and-update! row exists, commit! is [tab], and promotion is
   `to-persistent!` / the pscr_promote export — there is no `promote` row. Its
   open! call also uses the superseded 4-arg contract [spec0 spec1 nf consts]
   against the current [nf shape flags slo shi]. The property it pins (two keys
   under one forged hash stay two entries) is not expressible on the shipped
   surface — the hash is no longer an operand — and belongs to the port's own
   suite (pscr_run_reuse_test.vs, pscr_promote_pad_test.vs, pscr_large_key_test.vs,
   pscr_log_growth_test.vs), which is where collision coverage should be checked
   for existence before this row is deleted for good.

2. `out-of-order-close-traps` — same stale open! contract. The property (frames
   are LIFO; closing the outer frame first traps) IS expressible on the shipped
   surface. Replacement shape, to be proven on the pair before it lands
   (combiner spec 0/0 = all-min fields; the row adds no entries, so the spec is
   inert for this property):

   (deftest out-of-order-close-traps
     (let [t1 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)
           t2 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)]
       (is (thrown? Exception (vs.ThreadUnsafePscr/close! t1))
           "closing the outer frame while the inner is open traps")
       (vs.ThreadUnsafePscr/close! t2)
       (vs.ThreadUnsafePscr/close! t1)))

   open!'s argument shape is the aggregation helper's own (-agg-open-call in
   macros.vs: [nf (prog-h-tuple-shape nf 5) 2 slo shi], flags 2). If the pair
   shows open! answering 0 or close! not trapping in this shape, the row goes
   to the port lane with the probe output — it is not to be force-fit here.
