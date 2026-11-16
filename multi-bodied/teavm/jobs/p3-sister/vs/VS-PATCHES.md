# Phase 3 — VS-2 / VS-3 compiler patches (exact anchors)

Status: SOURCE, banked as artifacts. Applying either patch changes
the VS compiler; exercising a changed compiler requires a dev image
linked from a whole-tree records mint (the 1BRC lane's machinery) —
plain `vs test` compiles with the shipped pair and cannot run them.
They are therefore banked un-applied, each with its exact anchor in
the tree at the Phase-3 base pin (atom.broker main lineage as carried
on lane-m/teavm-c1), ready to apply in the same commit that first
mints a dev image. The protocols both patches call are PROVEN
end-to-end on the one-pump substrate (peer-sister ≡ the escalation
client over the real Phase-2 binding + the real sister; see
jobs/p3-sister/VERDICT.md).

## VS-2 — the Tier-B reader hook (vs/src/vs/reader.vs)

Anchor: `vs-cond-result` (reader.vs ~L1550). Today its `:else`
branch answers `(vs-cond-select reader pairs splicing 0)` — the
selected form, spliced or plain.

Rule (S3 §2.2/§2.3): when the selected feature is `:clj` AND the
namespace being read is Tier-B-marked in the loader config, the read
answers the marker form `(cohost.bodies-client/eval-in-sister
"<pr-str of the parsed form>")` instead of the form. Unmarked reads
are byte-identical (the hook is inert by default).

Patch points:
1. A loader-config atom in reader.vs beside `rc-mode`:
   `(def tier-b-nss (atom #{}))` — a set of namespace-name strings,
   populated by the loader from its config (the same place file
   dialects are chosen); the reader's current-namespace name is the
   reader state the spine already tracks per file.
2. In `vs-cond-select`, the match branch
   `(if splicing (splice-wrap form) form)` becomes: when the matched
   feature's name is "clj" and the current ns ∈ @tier-b-nss, answer
   the marker list — built with the reader's own constructors, per
   the `--rc` idiom in `vs-cond-result`'s preserve branch
   (reader-accum-push over reader-accum-new with
   `(reader-symbol "eval-in-sister" "cohost.bodies-client")` and a
   string leaf holding `(pr-str form)`); splicing a Tier-B arm is a
   named reader error (a spliced sister form has no meaning).
3. Divergence recorded: the payload is pr-str of the PARSED form
   (vs-cond-select works on forms, not source text) — comments and
   whitespace of the original arm are lost, unlike scan.cljc's
   byte-position-preserving splice on the cohost side. Positions in
   the marker are form-level.

Proof owed at mint time (the plan's shapes): a Tier-B namespace
whose :clj arm is shimmed-only reads + runs with the sister never
woken (wake counter 0); one unshimmed call in the arm wakes it
exactly at that call — the one-pump closing measurement is this
proof executed on the substrate (P3-WAKE / P3-LIB-A lines).

## VS-3 — miss-path escalation (vs/src/vs/interop.vs)

Anchors (interop.vs at the pin):
- `invoke*` (~L584): the `(if (nil? f) (-no-method! mname cn args)
  ...)` branch.
- `construct*` (~L429): the final `:else` after the Throwable arm.
- Static/field access lowers through the class namespaces'
  vars / `object-method` — the same nil-answer point as invoke*.

Rule (S3 §3.4 + the shim-boundary rule): a registry answer NEVER
escalates. On a miss:
- `invoke*`: escalate ONLY when the receiver is a handle value
  ({:vs-type c :cohost/handle h}) → descriptor {:op :invoke :class
  cn :member mname :receiver obj :args args} via
  cohost.bodies-client/escalate!. A shim instance missing a member
  keeps today's -no-method! exactly (the object lives in the VS
  host; the sister cannot consume it — S3 §3.5).
- `construct*`: on the final else, when a :clj leg is registered
  (cohost.vs-legs/resolve-leg!), escalate {:op :construct :class
  fqcn :args args}; with no leg registered, today's throw is
  unchanged (the sister-absent error shape is the status quo).
- Statics: same shape, {:op :static :static true}.

Reply/error mapping is cohost.bodies-client/unwrap-reply's: plain
values return; handle replies wrap as {:vs-type :cohost/handle};
error replies rethrow by class (the service's named refusals —
out-of-set / no-applicable-method / stale-handle — surface as
ExceptionInfo with the service's message, never silently).
