# Item 3b CLOSE-OUT — pscr_agg_test's stop, formally closed (PSCRFIX + PSCRFIX2, pair 6)

Closes DEFECTS item 3b ("which form throws the ClassCastException — not named
by reading"). All measurements on pair 6 (builder fff078ba, core 6f665968,
kernel 2a4912a5) via the DEFECTS bisect probe and PSCRFIX2's probes C/D/E.

## 3b answer, old surface (PSCRFIX, probes A/B)

There is no ClassCastException in any behaviour form. The stop is the
OLD-surface 4-arg call

  (vs.ThreadUnsafePscr/open! 16908544 0 4 [0 0 0 0 0 0 1 1])

itself, hit first by `collision-kept-separate` (probe A: RUN-TRIP form 106
vs.ThreadUnsafePscr/open!, rc=1, no FORM line) and again by
`out-of-order-close-traps` (probe B: RUN-TRIP form 103, same site). The
shipped open! is the kernel export pscr_open at arity 5
[nf shape flags slo shi]; a direct call at an unserved arity is thrown by the
shared DIRECT throw-1 adapter as the site's own name (boot.vs:6011, $gap
payload) — a wasm-level throw, not a language exception, so neither
(catch :default) nor a deftest survives it. Arity alone triggers; the 4th
argument is never evaluated. Fermi's "ClassCastException in one form" was the
harness-level description of this stop. Every behaviour form before the two
port deftests answers OK on pair 6 (probes A/B: forms 1–7, 9–12).

## The new-surface trap (PSCRFIX probe C; PSCRFIX2 probe D)

DEFECTS' staged replacement for `out-of-order-close-traps` (removals doc
item 2; apply_defects.py's NEW_TRAPS) re-expresses the property on the
shipped surface: open! ×2 under [nf (prog-h-tuple-shape nf 5) 2 slo shi],
then (is (thrown? Exception (close! t1))). Measured on pair 6:

- open! answers distinct non-zero handles (probe D STEP 2/3: 54722560,
  55095512). DEFECTS' first port-lane branch (open! answering 0) is FALSE.
- close! of the outer tab TRAPS — but with a raw wasm `unreachable`,
  uncatchably (probe D STEP 4, inside the try; symbolicated stack:
  prog:vs.ThreadUnsafePscr/close! ← … ← prog:vs.core/rt-try0 ← form104).
  DEFECTS' second port-lane branch (close! not trapping) is also FALSE.

Mechanism (program_runtime.vs at the pair-6 pin): pscr_close (:90446) is
(pscr_doclose (pscr_frameof tab)); pscr_frameof (:90095) — "the FRAME check
every row runs: the handle must name the live frame" — executes
(wasm/unreachable) when the handle is not the live frame. Every pscr row
runs this check (15+ call sites).

VERDICT: the trap is the SPECIFIED answer, not a port defect. The frame
contract is LIFO (C-8; the test file's own header: "an out-of-order close
traps (frames are LIFO, C-8)"; the port header cites its governing plan as
u2.2-plan §1 L-PSCR + §3 C-8 — plan text not in these trees, cited here as
the port header cites it). The check guards the raw-memory frame invariant:
the table is memory-model.md rule 12's per-thread scratch (read firsthand:
a `ThreadUnsafe…` global, throwaway memory outside the tally's lifetime
rules, "thrown away by its thread when done", the only word leaving a row a
boxed-Long handle — and the model's own idiom for a scratch-discipline
violation is a trap: "the scratch backstop traps one that reaches a counted
store"). doclose restores the saved RUN/TOP/END/FRAME words, so proceeding
past a failed check would restore the wrong frame's state. The unreachable
is the port's uniform invariant-violation idiom (cf. pscr_probe's
non-string-name check, pscr_combine's bad-op fall-through). What is wrong
is the ASSERTION MECHANISM of the staged replacement: (thrown? Exception)
cannot observe a hard trap in process — landed as staged, NEW_TRAPS kills
the pscr_agg test process at the assertion, replacing the old dead stop
with a new one.

DISPOSITION: PSCRFIX2's rewrite supersedes NEW_TRAPS
(fragments/pscr_out_of_order_close_rewrite.vs +
fragments/apply_pscr_rewrite.py, proof 16/16 in prove_pscr_rewrite.py):
new-surface opens; in process it asserts the handles are real and distinct
and that LIFO-order closes restore the frame state; the out-of-order trap
itself is pinned at program level by probe D, cited in the deftest comment
with the contract. Ride order: apply_pscr_rewrite.py runs AFTER
apply_defects.py; the applier accepts either predecessor text (original or
NEW_TRAPS) and both orders converge to the same file (sha c7984991d590…).

## Against the DEFECTS removals — what covers what

- `collision-kept-separate` — covered by the REMOVAL (apply_defects.py
  deletes it). Its property (two keys under one forged hash stay two
  entries) is not expressible on the shipped surface — the hash is computed
  inside probe; there is no operand to forge. Its home is the port's own
  suite. Probes A/B add the measurement that its first old-surface call is
  also 3b's stop (RUN-TRIP form 106).
- `out-of-order-close-traps` — covered by the REWRITE, as amended above:
  DEFECTS' removal doc marked it for the staged new-surface shape; the
  pair measurement keeps the shape and replaces the assertion mechanism
  (PSCRFIX2 rewrite supersedes apply_defects.py's NEW_TRAPS in the batch).
- The new-surface trap ADDS one thing neither document had: the trap class
  itself (hard `unreachable` via pscr_frameof), measured and named, with
  the contract citation. It changes no other row: every other pscr row's
  frame check is the same guard, and no behaviour form reaches it with a
  non-live handle.

## Full form census of pscr_agg_test on pair 6

forms 1–7 OK (probe A) · form 8 collision OLD-surface: RUN-TRIP at open! ·
forms 9–12 OK (probe B) · form 13 out-of-order OLD-surface: RUN-TRIP at
open! · form 14 new-surface: traps at STEP 4 (close! outer) BY CONTRACT
(probes C/D) · forms 15–17 OK (probe E, rc=0, "FORM probe-complete OK").
Probe E also rehearses the rewrite's positive half on pair 6: in-order
closes (close! t2, then t1) answer cleanly ("STEP 4i/5i … :closed") with
the same handles probe D printed (54722560 / 55095512). Every form of
pscr_agg_test is now accounted for on pair 6.

## Boundary, named and not claimed

pscr_combine's checked-+ overflow is also a raw `unreachable` in the port.
Whether a splice-compiled fold's overflow inside a user try surfaces as a
catchable exception or a hard trap on pair 6 is a SEPARATE, unmeasured
question (probe B's overflow-inside-try caught ArithmeticException via its
own path). No verdict here; it does not affect the close-order disposition.
