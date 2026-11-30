# Wave 6 PREP — in-guest actions with the tool-world check (close-out item 11)

Seat: teavm-driver. Branch `claude/bazel-w6-guest-actions`, cut from integration `ae99ee3df7`,
`--no-ff` merge of `claude/bazel-cap-p1 @ 21d4afd34c` (Capability Phase 1). PREP only: no wave gate
is claimed; stream 1 lands.

## What is here

- `src/vs/build_guest.vs` (`vs.build-guest`) — engine B's in-guest route (IMPL-PLAN §3.6, §5 W6-C):
  1. **session check** — the tool's declared world against the session grant, via
     `vs.host.roots/check-world!` with the session's `Roots` bound as `vs.cap/*roots*`;
  2. **grant check** — the action's grant may not widen the session's;
  3. **instance check** — `check-world!` against the tool instance's own `Roots` (built from the
     action grant) at instance start, so a mismatch fails before the body runs, not per-op.
  A refusal produces the §3.6 explanation and takes the host route when a host dispatcher is
  given; otherwise it throws `ex-info` with `:code "grant-refusal"` and `:capability`.
  `host-ops` derives the `VS_HOST_OPS` family list from a `Roots` record (grant-derived).
- `test/vs/build_guest_test.vs` — positive in-guest compile under grant (stand-in body), determinism,
  roots restored, instance roots; NEGATIVE FIXTURE `sockets-action` (tool world asks
  `wasi:sockets/tcp`, session grant has no sockets) → message equals verbatim
  `this action can't run in-guest: its tool needs wasi:sockets, session grant has none — dispatching to host Bazel`,
  `:capability "wasi:sockets/tcp"`; host fallback; grant widening refused; world mismatch at
  instance start.

## Drift banked

- Plan §2.1 puts the in-guest route in `src/vs/build_dispatch.vs`; W6-B owns that file's Bazel
  route, so this PREP uses its own namespace. Folding is a stream-1 decision.
- The gate's "miniature's Python leg" compile needs in-guest Basilisp, which is not on this box;
  the tests use a pure stand-in body under the real route and checks.

## Not done here (W6-C remainder)

- `src/vs/host.vs` convergence (§2.3): required-families manifest + startup `check-world!`,
  `VS_HOST_OPS` grant-derived at launch.
- Wiring into `vs.build-engine` dispatch (§3.4 step 4) and the W6-B host route.

## Folded (W6 convergence, claude/bazel-w6-prep, 2026-11-29 10:30 PM ET)

The drift above is resolved: per IMPL-PLAN §2.1 the in-guest route now lives in `src/vs/build_dispatch.vs`
(`vs.build-dispatch`) as the `:guest` case of `dispatch-action` (`route-of` picks the case; `:host` is W6-B's
host-Bazel route). `vs.build-guest` is deleted (it carried no records); its tests moved, every assertion kept,
into `test/vs/build_dispatch_test.vs`. The refusal text and the host fallback are unchanged.
