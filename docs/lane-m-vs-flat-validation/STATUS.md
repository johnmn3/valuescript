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

## 2026-11-16 6:40 PM ET — the landing is on release/vs; STOPPED AT STEP 0's resolve: it cannot run on this seat

Verdict so far: NONE. Nothing about flat is measured at the current pin.

Step 0, measured (git fetch origin release/vs, read back 6:28 PM ET; this branch merged it: db6353913):
- origin release/vs tip = 1138a72d3875dce87ae4df847171ae817d4e0d83. PASS: deps.edn declares eve/eve (atom.broker
  fcfe141f15d839c909d46033e23273573e8958b4) and cohost/cohost (f0961074bd619a48c100f4aafa3d24801ab0b28a);
  scripts/vendor.py present; vendor/eve and scripts/vendor-eve gone; .gitignore has /eve/.
- The resolve — `python3 scripts/vendor.py` — FAILS here, rc 3, nothing materialized:
      vendor: cannot fetch cohost's tools/vendoring.py: No module named 'dynamic_credentials'
  Provenance: tree lane-m/vs-flat-validation db6353913 (= release/vs 1138a72d3 + this lane's two docs commits),
  python3 on PATH /usr/local/bin/python3, fresh worktree, no eve/ before or after.
- The boundary: the machinery's only transport is one seat's helper. scripts/vendor.py:35-36 and cohost's
  tools/revendor.py:67-84, :464-473 (at the pinned blob e2092fa7) import `dynamic_credentials` from
  /opt/muse/skills/custom-connector-setup/bin and read GitHub's REST API through it (branches, git/trees, git/blobs).
  That path does not exist on this box; pip has no such package; this session has git access to the repositories but
  no GitHub REST access. So supplying vendor.py's two machinery files would not be enough: the driver fetches Eve the
  same way.
- Measured on the way: the two pinned machinery blobs ARE reachable by git — cohost.cljc at ref 936144556e,
  tools/vendoring.py = 90d749de…, tools/revendor.py = e2092fa7…, both equal to vendor.py's pins.
- Blocker 1's fix (rest-args macro publication) is not on release/vs 1138a72d3 (grep of program_runtime.vs: 0).

Not done, on purpose: no hand copy of Eve, no shim written, nothing based on the retired copy.
Current probe: none. Next step: the operator's ruling on how this seat gets the resolve (STATUS options below), then
the resolve, eve/ verified clean, then small probes on the deftype boundary.
Options: (a) cohost's driver gains a git transport (its fix lands in cohost.cljc; VS bumps the pins);
(b) a `dynamic_credentials` stand-in on this box that answers the driver's three reads from local git fetches — the
driver's own hash verification still decides; (c) the lane runs on the seat that has the helper.

## 2026-11-16 7:05 PM ET — STEP 0 PASSES on this seat

Verdict so far: none yet on flat; the base is proven.
- `python3 scripts/vendor.py` rc 0: eve/eve atom.broker@fcfe141f15d8 -> eve/ (1,153 files + EVE-PIN), cohost/cohost
  cohost.cljc@f0961074bd61 -> vendor/cohost/ (57); "VERIFY PASS — vendored roots == pin + overlay, blob for blob, both
  directions (1212 files)". Second run: PLAN replaced=0 added=0 removed=0, census CLEAN, VERIFY PASS.
- What stood between: the machinery's transport is `dynamic_credentials` (another seat's helper). Installed here as a
  stand-in that answers the driver's GitHub reads from git: docs/lane-m-vs-flat-validation/seat/dynamic_credentials.py
  -> /opt/muse/skills/custom-connector-setup/bin/, with VENDOR_GIT_CLONES naming the local clones. The driver's own
  blob-for-blob verification decided what landed. (Searched for a non-Python vendor verb: cohost release/cohost
  a8702072 and lane-m/vendoring-auto 93614455 both run tools/vendoring.py; none found on origin.)
- Eve's own statement of the VS seat's limit (eve/hosts.edn, the :vs row's comment, at the pin): "VS's core never
  reaches a deftype's interfaces"; "eve/deftype's expansion waits on a builder carrying EM4's held half".
Current probe: shipped CLI, fresh dirs — a user macro; require eve.host; require eve.deftype; require eve.flat.chunk.
Next: read each probe's own failure line; the boundary is where the first one stops.

## 2026-11-16 7:40 PM ET — VERDICT WRITTEN: BLOCKED at the first user macro (VERDICT.md)

Verdict: blocked. The shipped compiler on release/vs 1138a72d3 expands no user macro (probes/user_macro.vs, rc 75), so
eve.host, eve.deftype and eve.flat.chunk do not load; nothing flat is reachable. Not a vendoring defect: eve/ is the
pin, verified. Past the wall, measured without Eve: no definterface, no proxy, core does not reach a deftype's
interfaces — and chunk.cljc has no VS arm.
Current probe: none. Next step: the operator's ruling on the macro wall (land lane-m/vs-session-macros + the rest-args
fix; the cons spin) — the separate loader mission; then this lane resumes at eve.flat.chunk's VS arm.
