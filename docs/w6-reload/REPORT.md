# Item 11 — Wave 6 PREP: install + reload on the fast loop (W6-A prep)

PREP only: no wave gate claimed, nothing landed (stream 1 lands). Branch `claude/bazel-w6-reload`, cut from integration
ae99ee3df7, with claude/bazel-cap-p1 @ 21d4afd34c (fast-forward) and claude/bazel-linker-gate-at-bar @ f9aa1638 (the
item-10 harness and named gate) merged in.

## What it does

`src/vs/build_install.vs` (ns `vs.build-install`, pure, no records) plans an edit on the running image:

- **Install.** Engine B's `edit` on the unit graph (from build-gen via `vs.toolchain.repl-build/project-graph`) gives the
  dirty set. The edited units are installed (THE SESSION compiles them, the embedder installs them record by record:
  item 10's path). Their dependents become *reload-pending*, dependency-first. Units outside the cone are never touched;
  the action log records every install and reload, which is the proof.
- **Reload.** A dependent is re-evaluated in place. The default scope (`:captures`) re-sends only its forms that capture a
  changed value: every non-fn form naming `<edited-ns-or-alias>/x`, plus later defs that use a re-evaluated def. A
  `defn` is never re-sent because it reaches the new value through its Var. Scope `:namespace` re-sends every form.

## DP-3: the `:reload` default — DECIDED

**John, 2026-11-29 8:56 PM ET: the default is `:wait-crossing`.** That is already `vs.build-install/default-policy`, so
no code change; `:proceed-stale` stays available per namespace (bazel.vs.edn `:reload`) or by the operator switch.


Two options for what an eval does when it calls into a namespace whose reload is still pending:

- **`:wait-crossing`** (the default; IMPL-PLAN §3.4's working assumption). The eval waits: the reload runs first, in
  the same request, so the answer is always the **new** value. Evals that do not touch the namespace proceed.
- **`:proceed-stale`**. The eval answers at once from the **old** value and carries a note
  (`pending-reload: rl.app (stale since edit k, after rl.base; policy :proceed-stale)`). The reload runs right after
  (the drain), so the next eval sees the new value.

How the switch works (highest wins):
1. the operator's switch: `--reload wait-crossing|proceed-stale` on the harness (`vs.build-install/config`'s `switch` argument);
2. the project's `bazel.vs.edn` `:reload` map: `{:default <policy>, <ns> <policy>}`, where a namespace's own entry
   always wins over any default;
3. the code default `vs.build-install/default-policy` = `:wait-crossing`.

Unknown policy names refuse with the allowed set. Changing DP-3's answer is a one-word change to `default-policy`.

## Tests

- `test/vs/build_install_test.vs`: 59/0 (switch resolution, install/pending, crossing, both policies, mixed
  policies, action log never names `rl.other`, reload scope and payloads).
- Suite at c52f4608: build_install 52/0, link_latency 74/0, wave2_gate 19/0, build_engine 135/0, build_gen 26/0,
  repl_build 24/0, session_hook 32/0, build_keys 49/0 (walled once under disk pressure with compile rc 1; passed 49/0 on rerun).
- Base after the cap-p1 merge: cap 411, host_carriers 241, host_roots 48, build_cas 153, build_model 51,
  bazel_parse_check 39, build_proof 19, build_starlark 61, build_starlark_fresh 23. All passed, 0 failed.
- Freshness PASS on both halves, key table 527/527, records check (compiled wasm) 18634 · stale 0 · doubled 0.

## Latency (item-10 harness, case `reload`, fixture `test-fixtures/build/reload`, n = 40 per case)

Box: 8 CPUs, shared, load average 8–11 during the runs. Harness wasm sha256 96eb3720e302…, dev image key
f7a16406d0478f27-b5ccd216bf310933. Bar (John, 2026-11-29 5:32 PM ET): p95 ≤ 250 ms, every edit < 1000 ms, all answers right.

| run (scope :captures) | case | median | p95 | max | right |
|---|---|---|---|---|---|
| `--reload wait-crossing` (default), 6:38 PM ET | reload-wait (install + reload + call, one request) | 198.1 | 238.3 | 328.5 | 40/40 |
| | mini | 110.1 | 136.9 | 149.7 | 40/40 |
| | pathlast | 156.9 | 222.7 | 315.5 | 40/40 |
| | **all → GREEN** | 156.9 | 233.1 | 328.5 | 120/120, 0 bad rows |
| `--reload proceed-stale`, 6:39 PM ET | reload-stale (stale answer + note) | 103.9 | 114.2 | 135.6 | 40/40 |
| | reload-drain (reload + call → new value) | 116.3 | 126.1 | 130.4 | 40/40 |
| | mini | 107.6 | 132.0 | 182.1 | 40/40 |
| | pathlast | 147.2 | 162.3 | 165.9 | 40/40 |
| | **all → GREEN** | 113.2 | 148.5 | 182.1 | 160/160, 0 bad rows |

Item-10 gate cases (mini, pathlast) in the same runs: no regression past the bar (combined p95 well under 250 ms; item 10
was accepted at 160.3 ms).

Diagnostic at c52f4608 (scope `:namespace`, every form re-sent, load average 5.6–11):
reload-wait median 432.5, p95 626.2, max 636.5 → RED on p95. In that same contended run the unchanged mini and pathlast
cases also came out about 2× slower than in the GREEN runs. The capture scope (only forms that capture a changed value)
is what brings `:wait-crossing` under the bar; its p95 of 238 ms leaves little headroom on a loaded box.

Runs: `docs/w6-reload/runs/`. Re-run with:
`vs-aot --host --inherit-env --dir /::/ link-latency.wasm --root <tree> --embed <vs-embed> --work <dir> --cwasm <dev.cwasm> --n 40 --cases mini,pathlast,reload --reload wait-crossing|proceed-stale`
