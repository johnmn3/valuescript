# lane-m/vs-flat-validation — STATUS

## 2026-11-16 10:25 AM ET — STOPPED AT STEP 0: the vendoring landing has not reached release/vs

Verdict so far: NONE at the current pin. Step 0 fails, so nothing is validated.

Step 0, measured (git fetch origin release/vs, read back 10:20 AM ET):
- origin release/vs tip = 5815b56d20dd6a7885d180ac82a7a10c44cfebf4 (this branch's base).
- deps.edn at that tip is `{:paths []}` — no eve/eve, no cohost/cohost declaration.
- scripts/vendor.py: absent. No repo-root eve/ rule.
- The tip still carries the RETIRED setup: committed vendor/eve (release/eve-0.9.3.2 @ e31a079875ff) and scripts/vendor-eve.
  Its own head commit is the one that added them.
- Where the landing is: origin lane-m/vendoring-auto @ 5fd95d615 — deps.edn declares eve/eve (atom.broker
  fcfe141f15d839c909d46033e23273573e8958b4) and cohost/cohost (cohost.cljc f0961074bd619a48c100f4aafa3d24801ab0b28a),
  scripts/vendor.py present, no vendor/eve, no vendor-eve. Not merged into release/vs. cohost's release/cohost exists
  (a8702072c1d3). I have not run its resolve.

Earlier work, and its standing under this mission (branch claude/awesome-sagan-ri6xi7):
- Every flat/Eve measurement there ran against the retired vendor/eve at e31a0798 (not the declared pin fcfe141f) and a
  hand-made scratch copy of it ("eve-vehicle"). Under this mission's rules those are UNVERIFIED at the current pin:
  wrong Eve copy, wrong pin, and the scratch copy is the improvisation the mission forbids. Not a verdict.
- VS-only probes there used no Eve and stand as measured at release/vs 5815b56d (wasmtime 45.0.1, fresh dir each):
  definterface unresolved; proxy unresolved; clojure.core count/seq/reduce/conj/get/= do not reach a deftype's
  clojure.lang interfaces. Whether Eve at fcfe141f needs any of them on the VS seat is NOT measured.
- Known blocker 1 (rest-args macro publication): fixed on claude/awesome-sagan-ri6xi7 (5b8f41cd source, 1cbe0ac7
  record). release/vs 5815b56d does NOT carry it.
- Known blocker 2 (cons in a loaded macro body spins): repro test-xfail/session-macros/cons_in_macro_body.vs on that
  branch. Not fixed, not to be fixed here.

Current probe: none. Next step: the operator's ruling — land lane-m/vendoring-auto on release/vs (or name it as this
lane's base); then step 0 again, then small probes.

## 2026-11-16 1:10 PM ET — step 0 re-checked: still not on release/vs; a landing candidate has appeared

Verdict so far: NONE. Still stopped at step 0.
- origin release/vs tip = 5815b56d (unchanged): deps.edn `{:paths []}`, no scripts/vendor.py, retired vendor/eve + vendor-eve present.
- NEW: origin temp/vendoring-landing-vs — five vendoring commits directly on top of release/vs 5815b56d; its head moved
  while I read it (ls-remote 7593df3e0, then fetch 0397d5618), so it is being pushed now. At 0397d5618: deps.edn declares
  eve/eve fcfe141f + cohost/cohost f0961074; scripts/vendor.py present; .gitignore has /eve/. It STILL carries the
  retired vendor/eve and scripts/vendor-eve. It does not carry blocker 1's fix.
- lane-m/vendoring-auto @ 5fd95d615 unchanged (same declaration, no vendor/eve).
Current probe: none. Next step: when release/vs carries the landing (or the operator names a base), re-cut this lane
from it, run the one resolve, verify eve/ clean, then small probes.
