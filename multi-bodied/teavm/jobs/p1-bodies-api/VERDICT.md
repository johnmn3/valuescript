# P1 — bodies.cljc API shapes: VERDICT PASS (Lane E2, 2026-11-13)

Proof for Phase 2 step 1 (S2 §8 P1). The §3.2 API itself landed
upstream as c1 commit 42bb7c0efe9e ("Phase 2 (G5): bodies.cljc
one-thread API"), byte-identical on lane-m/teavm-c1 and
lane-m/cohost-on-eve-0931 (blob 838710931e, both tips, verified
firsthand by this lane); this artefact set is the behavioural
proof that was still owed.

Harness: J, one JVM process, clones atom.broker @ c1 tip
8dad239d + cohost.cljc @ main; deps composition copied from the
tree's own multi-bodied/probe/run-jvm-hosting.sh; hosting =
cohost.atom-eve-file over a fresh domain dir; two bodies :a/:b
in one process; the pump serves both inboxes via serve-turn.
Driver: run-p1.sh (fresh domain per run; mode new = tip
bodies.cljc, mode old = pre-refactor blob 8fb955d632 overlaid
first on the classpath). Script: p1.clj. Outputs: out-new.txt,
out-old.txt (this directory).

Results (new mode, all legs):
- call: form 42, :cid 42; error ex-data {:body-error {:error
  {:message "Divide by zero", :class "class
  java.lang.ArithmeticException"}}, :body :b}, message
  "cohost.bodies: body :b error: Divide by zero"; timeout
  ex-data {:body-timeout true, :body :b} after exactly 5 sleeps
  (max-polls = 500/100).
- call-async: ticket {:cohost.bodies/ticket true, :to :b, :id
  "a-…"}; await -> form 42, :cid 42, :var 42.
- await error: ex-data and message BYTE-IDENTICAL to call's.
- await timeout: {:body-timeout true, :body :b} after exactly 5
  pump calls at :timeout-turns 5 (counter-verified).
- Callback leg (D-T4): :b's served form call-asyncs :a and
  awaits it through the shared pump while :a awaits :b ->
  {:callback 3}; composes, no deadlock.
- Regression: the call-leg lines (CALL-*/ERR-CALL-*/
  TIMEOUT-CALL-*) are BYTE-IDENTICAL between the tip file and
  the pre-refactor file (driver diff: CALL-LEGS IDENTICAL);
  BODIES-API DONE + BODIES-API OLD DONE both printed.

Harness preconditions found en route (run 1 failures, mine):
(i) the harness process must install a host adapter (require
cohost.hosts.auto) or eval-request's error path throws through
serve-once! and the unprocessed request wedges that body's
inbox on every later pass; (ii) a script that must compile
against both file versions resolves the new vars at runtime —
var references are compile-time.
