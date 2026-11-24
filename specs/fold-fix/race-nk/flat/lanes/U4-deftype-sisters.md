# U4 — deftype / defrecord flat sisters, field reads as loads (wave 2; PLAN.md unit 4)

Two lanes, one per repo, no shared file. Read first, both: the parent `/home/user/atom.broker/CLAUDE.md` conduct rules
("Phantom defects" above all), `lanes/README.md` (your rules), `CONTRACT-flat-io.md`, `../PLAN.md` unit 4, and the
operator's words that start PLAN.md ("it needs to be integrated into deftype, like in eve").

---

## U4a — eve's sisters over eve.flat-io, on the JVM, bb and Node

**Repo / worktree / branch:** eve (atom.broker) `/home/user/w/eve-u4a`, local branch `flat-u4a`, from
claude/nice-keller-r7n2fz at the wave-1 collation (036644a5c8). Also read eve's `doc/flat/FORMAT-V1.md` §6,
`doc/flat/FLAT-IO.md`, `doc/flat/lanes/status/COLLATION.md`, and `src/eve/flat/sister.cljc`'s ns doc.

**Where it stands.** `src/eve/flat/sister.cljc` (522 lines): every eve-deftype type gets a flat kind (the sister) whose
field reads go to column[row]; registration, the layout fingerprint, the writer's rep converter. Its test is
`test/eve/flat/sister_test.clj` — JVM only (a `.clj`). Its ns doc says the chunk is JVM-only "at this pin", which wave 1
changed: the chunk now runs over eve.flat-io on the JVM, bb (portable) and Node (the js root).

**The work.**

1. Re-derive the sister suite on the JVM at your base (the `:jvm-test` alias, namespace filter) — numbers + provenance.
2. Sister field reads through `eve.flat-io` alone: a sister's field read is the seam's typed read at column[row]
   (`fio/i64` / `fio/f64` / … or a `fio/tuple` row), with no host branch left in sister.cljc's byte reads (as U2a did to
   chunk.cljc). A field read on the JVM must not reflect (`*warn-on-reflection*` clean for sister.cljc).
3. The suite on three hosts: port `sister_test.clj` to `.cljc` (or add the bb / Node runner rows the way U2a's
   conformance test runs on three hosts) and run it on the JVM, bb 1.12.218 and Node (shadow-cljs, the `:node-test`
   target with a namespace filter).
4. The 1BRC shape with a record: xp/flatx's map of 407 station keys → a Stats eve-deftype (`[min sum max count]` as
   four long fields) instead of a vector: pack, get ×407, a field read on every row (`(:min s)` summed over the map),
   format, `equal?` against the persistent map — on the three hosts, before (vector values) / after (record values).

**Done bar.** The sister suite green on the JVM, bb and Node (N tests / M assertions each, the three equal or the
difference named); sister.cljc reflection-free on the JVM; the flatx-record table on three hosts. Expected scoreboard
delta: sister tests 1 host → 3; flatx gains the record column. Deliverable: commits on flat-u4a; your ledger
`doc/flat/lanes/status/U4a.md` in your worktree.

---

## U4b — VS: a record-valued fold on the flat path, a field read on a cursor row as one load

**Repo / worktree / branch:** valuescript `/home/user/w/wt/u4b`, local branch `flat-u4b`, from 1brc-race-nice-keller at
the R8 landing. Also read the race-nk LOG from "VSF PROBE" on, `r7/vsf_an.vs` (the cursor sites) and `r7/vsf_core.vs`.

**Where it stands (R8).** The ROW fold's answer is a FlatMap whose rows are i64 tuples (`__row-flat`, analyzer.vs
`rd-tpl-vsf`); the cursor sites lower `(nth v J)` on a row to one load; since R8 every other read of the FlatMap is a
core arm (U1). A fold whose value is a RECORD — `(defrecord Stats [mn sm mx ct])`, `(->Stats t t t 1)`,
`(:mn s)` / `(.-mn s)` — is not recognized as a ROW site at all today (measure it first: `VS_ROW_TRACE=1` on a
compile of the variant below).

**The work.**

1. The variant specimen: `specs/fold-fix/race-nk/flat/u4b/vanilla_record.vs` — vanilla_stream.vs
   (specs/fold-fix/probes/) with the station value a `Stats` record and every `(nth s J)` spelled `(:field s)`; its
   output must equal cfast's (the hash in `r7/r7hash.tsv` for each input). Measure it on R8 as written (time + hash).
2. The ROW site for a record value: the fold's value is a record of long fields whose constructor call is the
   assoc's value — the same plan as the vector value (fields in declaration order = the tuple's columns). The
   `__row-*` helpers are the other race lane's (COOP rule 2): write your helper changes, then post them in your
   ledger for the coordinator to post before any mint; do not assume they land unposted.
3. The flat answer for a record: the FlatMap's rows read whole as the RECORD (its constructor over the row's longs,
   type and field names exact — `(= row (->Stats …))`, `(class row)`, `(:mn row)`, printing), and a cursor site's
   `(:mn s)` / `(.-mn s)` on a row lowered to one load, as `(nth s 0)` is.
4. Test the way U1 did without a landing (U1's brief, "How to test without a landing"; `r7/gen_r7probe.py`): your core
   and analyzer forms as program defns over the real ROW fold, then flatsem-style twins (no force / forced) on the three
   r7/sem inputs.

**Done bar.** vanilla_record.vs answers = cfast's on NK1 v500k and m5 through the probe route; the twins identical; the
record row reads equal the record a HAMT program builds (=, hash, class, print); the field read on a cursor row
measured as a load (the traced compile shows the site; ns/row beside vanilla's). Expected scoreboard delta: the
record-valued vanilla from "no ROW site" to the flat path, its ns/row within 10 % of vanilla's on the same pair.
Deliverable: commits on flat-u4b (`.vs` source; the coordinator mints and lands); your ledger `status/U4b.md`.

**Not this lane:** eve (U4a, U3); the U2.2 tuple defects (rseq, tuple-as-key) unless your row-as-record needs them —
then they are yours, measured first.
