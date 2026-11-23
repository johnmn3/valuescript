# TOOLING — U2.2 area map (read-only reader; replacement planning workflow)

**Scope.** U2.2-CHANGES §1e's two code rows — the `GUEST_SWITCHES` plumbing in
`vs/scripts/vs-wasm-leg` and the B7 exclusion in `vs/wasm-threads/transform.py` — plus the
§1e ledgers row, the banked-driver precondition the probe pairs ride on, and an audit of
whether every other area's `validate_in: probe-pair` rows have a working route through this
tooling on the installed pair.

**HEAD.** `claude/vs-1brc-o4c` @ `11b29751fb3a` (verified by `git ls-remote` + fetch;
all lines below are HEAD lines read at that tip — the change list's lines are at
`3605388ae` and have drifted, noted per row). Installed pair: `61a516abcfb768a3` / core
`18129d6590733da6` over kernel `1a625b5a` (HANDOFF.md; U2.1-RESULT.md).

**Read.** U2.2-CHANGES.md §0 item 4, §1e, §2, §3; the closing brief
(`docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md`) switch spec at
:1138-1160 and :595-609; `reviews/filewindow-2.md` B7 (:193-212 — B7's only appearance;
filewindow-1.md has none); HANDOFF.md drivers paragraph; the banked TUP and LV plans in
`u2.2-plan/u22-lane-plan.journal.partial.jsonl` (format exemplar; both already cite this
area's rows as dependencies); `vs/scripts/vs-wasm-leg` at :377-381, :1550-1563, :1714,
:2482-2521, :3296-3330, :3364-3374, :3849-3853; `vs/wasm-threads/transform.py` at :1-20,
:162-172, :267-297, :309-327, :986-988, :1027-1031; tree-wide greps for the nine switch
names and for `getenv "VS_` reads.

**The headline fact.** All nine switches are **absent on both sides**. A tree-wide grep
(`vs/src`, `vs/scripts`, `vs/toolchain`, `vs/wasm-threads`, `vs/test`, the u2 bench dir,
docs) finds `VS_F2 VS_F4 VS_F5 VS_F5_TRACE VS_TUPLE VS_STAB_VEC VS_LINEVIEW VS_F6
VS_F6_FWD` only in documents: the closing brief, U2.2-CHANGES.md, and the planning
workflow/journal. No guest source reads any of them; `vs-wasm-leg` forwards none of them.
So no switch is "exists but unplumbed": each is a two-sided row — this lane plumbs the
name through the leg (one edit, below), and the owning area writes its own
`(System/getenv …)` reader (the pattern at `analyzer.vs:3888` for VS_F1 and
`jit_wasm.vs:2176-2178` for VS_F3a–VS_F3r/VS_RUNG). This is the exact defect Unit 1
measured — "every switch was ignored" (brief :1155-1156, u1 CHANGES row 11) — and §2
already sequences "the switch plumbing" into probe pair 1.

## Rows

| id                                                                                | files / forms (HEAD lines)                                                                                                                                                                                                                                                                                                                                                                                                                                 | design                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | test                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | validate_in                                                        |
| --------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------ |
| SW — the nine switches reach the guest                                            | `vs/scripts/vs-wasm-leg`: `GUEST_SWITCHES` array **:1557** (exactly as the change list describes: `(VS_F1 VS_F3a VS_F3b VS_F3c VS_F3d VS_F3e VS_F3f VS_F3h VS_F3r VS_RUNG)`, VS_RUNG last); `guest_env_args()` :1558-1563; its sole consumer `compose_argv` at **:1714**; `compile_cache_key()` (def :2482), its `switches` line at **:2516** (change list cites :2512 — drifted; LV's plan already corrects it to :2516); header doc enumeration :377-381 | Append the nine names after `VS_RUNG` in the one array. That is the whole mechanism: `guest_env_args` emits `--env NAME=value` for each member that is set, and `compile_cache_key`'s switches line already iterates the same array, so the key gains all nine with no second edit — the change list's claim verified verbatim. Also extend the header doc list at :377-381 (a third enumeration of the same set, in the same file, which the change list does not name). The leg is bash committed as source (brief :1151): the edit is live in the lane's worktree immediately — no mint, no pair, no install step. Values pass through verbatim; vocabularies are the readers' business (brief :1158-1159: VS_TUPLE `auto`/`force`, VS_LINEVIEW `auto`/`force`, VS_F6 `0` = original form, VS_F6_FWD on under the proof / `why` prints / `0` off). No program-side plumbing is needed: at HEAD, zero `getenv "VS_` reads exist in `program_runtime.vs`, `core.vs` or `eve.vs` — every existing read is compiler-side (analyzer.vs, jit_wasm.vs) inside the one guest process the leg launches, so the single `--env` point covers run/compile/test/eval (all compose through :1714).                                                                                    | Change list's checks, confirmed present: `--print-argv compile <f>` (dispatch :3851-3853; prints `compose_argv`, which embeds `guest_env_args`) — run it with e.g. `VS_F5=1 VS_TUPLE=force` set and see both `--env` pairs in the argv; `--self-test` case 1 (:3372-3377, "the composed argv is THE INVOCATION, exactly"). Caveat the planner must hear: case 1 builds its expectation **from `guest_env_args` itself** (:3374), so it cannot catch a missing array member — the set-switch `--print-argv` check is the only one of the two that can. End-to-end proof (a set switch visibly changing a guest: `VS_RUNG=why` lines, an F2/F4 behavior delta) rides probe pair 1, whose assembly must include the edited leg. | both                                                               |
| B7 — no `ThreadUnsafe_` global enters the mesh's adopted image                    | `vs/wasm-threads/transform.py`: `image_globals` **:267-297** (change list cites :263-293); its report at :1027-1031 (`globals image: N relocated-leaf globals…`, stderr); invoked by the leg's `cli_mesh()` at :3330 and directly by the wasm-threads test harness                                                                                                                                                                                         | The hazard (filewindow-2 B7, BLOCKING): `image_globals` selects mutable i32 globals whose every `global.set` is inside `_start`, **by index alone — it never sees a name** (:283-297). If F5's tier-2 inlining puts a bump of `ThreadUnsafe_THW_PSCR_TOP` into a top-level arm compiled into `_start`, and no other function sets it, the global is adopted by every worker: all workers bump main's TOP into main's run — shared scratch, breaks the per-instance PSCR property (PLAN.md:119). The amendment (fw2 :207-211) has two halves: an emitter discipline (tier 2 inlines loads of TOP, never sets, or calls a bump row — F5a/F5p's side, not this file) and a transform-side assertion ("no `ThreadUnsafe_` global's index is in `img`; find the index from the kernel's name section or the link map"). The second half needs a name channel transform.py does not currently have: its `.names` sidecar resolves **function** names only (`find_func` :319-327) and "carries no kernel names by design" (:986-988, L05). Which mechanism lands is OD-1; the row is written so any of the options slots in: the change is confined to `image_globals` + the :1027-1031 report, so U2.4's later filewindow work in this same file does not rebase over a rewrite. | A fixture in the `vs/wasm-threads/tests/hmark_emit.py` shape (the existing transform-unit precedent: runs transform.py as tooling under test): a synthetic module whose `_start` alone sets a mutable i32 `ThreadUnsafe_`-named global, asserting the transform excludes it or refuses it (per OD-1), plus a control module with an ordinary `_start`-only global still adopted. End-to-end belongs to F5p: `tests/kernel_direct_pscr_backstop.py`'s `globals_per_instance` check (:18, :134-148) already names this exact property and currently reports NOT-YET ("no `ThreadUnsafe_THW_PSCR_*` global yet") — it flips when F5p's globals exist and B7 holds.                                                              | static (fixture); the mesh end-to-end is F5p's row, see collisions |
| DRV — the banked drivers point at a dead session (precondition, ownership = OD-5) | `vs/bench/runs-2026-11-06/u2/u2.1/drivers/` — all nine banked (pair.sh, install.sh, measure.sh, tests.sh, ab.sh, renc.sh, kernel.sh, rigs-kernel.sh, preflight.py). `S=` at pair.sh:8, install.sh:7, kernel.sh:7, measure.sh:8, renc.sh:9, rigs-kernel.sh:6, tests.sh:7, ab.sh:5 — every one `/tmp/claude-0/-home-user/2b6d9dec-…/scratchpad`; ab.sh:5 also `V=/home/user/atom.broker/vs`                                                                  | HANDOFF.md says "adjust S= first"; verified: as banked, every driver writes into the stopped session's scratchpad (and ab.sh into a home layout this box does not have). They are **not** reusable as-is. The fix is a repoint of `S=` (and ab.sh's `V=`) to the successor's own durable scratch — per standing rules the scratch must live under `~/workspace`, not a `/tmp` wipe zone. This plan names it as a row so the planner assigns it once; six lanes each re-deriving it is the alternative. The tooling rows SW/B7 themselves do not use the drivers; every probe-pair validation in the unit does (pair.sh is the pair builder: mint → link → land → tests → compiles → K1 guard, env `MINT_FILES`, `PAIR_PHASE=mint\|link`).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  | After the repoint: `pair.sh` with `PAIR_PHASE` unset on an unchanged tree reproduces U2.1's installed-pair shape (its own tests + K1 guard lines), i.e. the route is proven before any U2.2 edit rides it.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   | static                                                             |
| LEDG — §1e ledgers (docs; cross-owned)                                            | §1e third bullet: eve FORMAT.md (code 5, seqkind 4 and 5, +257, the scratch header, the line-view typekey); `vs/docs/memory-model.md` rule 12's boxed-Long reading with Q1 quoted; `docs/semantics.md` §Parallel dispatch rewritten; `L06-auto-parallel.md:60-62` marked superseded by Q4                                                                                                                                                                  | Mapped here because §1e is this area's section, but the lines are already claimed from the other side: TUP's plan lists "the ledger lines: code 5, seqkind 4, +257" under its `blocks`, LV's lists "the line-view typekey and seqkind 5". Recommend the planner leave each ledger line with the area whose code it documents; tooling's only stake is that they land in the same landing, since the done bar reads them as part of the record. One inherited open item, already in TUP's `unclear`, cross-referenced not duplicated: "'eve FORMAT.md' matches no file" (candidates `vs/docs/extcid-v3-format.md`, `eve/doc/unification/FORMAT-DECISIONS.md`).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | Static: the lines exist in the named docs at the landing; FORMAT.md's identity settled in TUP's OD list.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | static                                                             |

## Switch → area dependency table (for the planner)

Every row below depends on SW landing in the same worktree **before** its switch-gated
validation runs; §2 already puts "the switch plumbing" in probe pair 1 alongside
CF/ARM/ST/F2/F4/LV/SPL, so pair 1's leg must be the edited one from the start.

| switch      | values (brief :1158-1159)                    | read by (owner area / change-list row)                                                      | what breaks without SW                                                                                                                                   |
| ----------- | -------------------------------------------- | ------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| VS_F2       | set / `0` off (F3 pattern)                   | F2 — jit/backend area (§1b): `sr_root` scalar replacement                                   | F2's A/B and `sra_tuple_test` compare a switch that never arrives: both arms identical, silently                                                         |
| VS_F4       | set / `0` off                                | F4 — ports (§1c): `bw_root` byte windows                                                    | `bytewin_test` runs the unfused arm under both settings; done-bar byte-window rows unreadable                                                            |
| VS_F5       | set / `0` off                                | F5a — macros (§1a) + F5p — ports (§1c): PSCR aggregation, `pscr_promote`                    | `pscr_agg_test` and the F5 mesh run cannot select the table path                                                                                         |
| VS_F5_TRACE | set (trace to stderr)                        | OP68 — jit twins (§1b)                                                                      | Done bar §3: "at 1 worker on serial wasmtime: VS_F5_TRACE tier 2 taken" is unobservable                                                                  |
| VS_TUPLE    | `auto` / `force`                             | TUP — ports (§1c), TUPc — core (§1d), HINT door (§1a)                                       | Done bar §3: vanilla IDENTICAL under `VS_TUPLE=auto` is untestable; the `VS_TUPLE=force` deftest rerun (TUP's test) cannot be forced                     |
| VS_STAB_VEC | `1` in the done bar; default per PLAN.md:203 | **reader unassigned** — TUP's plan flags it: "F5a decides where VS_STAB_VEC is read" (OD-2) | Done bar §3 line 1 (IDENTICAL under `VS_STAB_VEC=1`) has no reader to arrive at, plumbing or not                                                         |
| VS_LINEVIEW | `auto` / `force`                             | LV — core (§1d), LVp — ports (§1c)                                                          | The `VS_LINEVIEW=force` deftest rerun (LV's test) cannot be forced; LV's depends_on already cites this row. Read mechanics unspecified by any row (OD-3) |
| VS_F6       | `0` = original form                          | F6a — macros (§1a), F6c — core engine (§1d)                                                 | `fold_par_test`'s serial/original comparisons (S1–S4 equal under `VS_F6=0`) compare a program against itself                                             |
| VS_F6_FWD   | on under the proof; `why` prints; `0` off    | FWD — analyzer (§1a): def-elision proof                                                     | `def_elision_world_test`'s observable (`F6-FWD <ns>/lines` under `=why`, silence under `=0`) never fires                                                 |

## Probe-pair route audit (installed pair 61a516ab over kernel 1a625b5a)

Do the other areas' `validate_in: probe-pair` rows have a working route through this
tooling? **Yes, with three named exceptions** — none of them in the switch plumbing itself:

- **The route**: the leg (all modes compose through `guest_env_args` at :1714) + the
  banked `pair.sh` driver. Conditional on (i) SW's edit being in the worktree's leg before
  pair 1 is assembled, and (ii) DRV's repoint. Until SW lands, a switch-set compile is
  doubly wrong: the env never reaches the guest **and** the compile cache would serve the
  default compile's entry, because the key's switches line lacks the new names — the
  silent failure, again. After SW, both are fixed by the same edit.
- **Exception 1 — LV-0 (representation)**: LV's table says `static`, but its test text
  demands a _compiled_ probe on the installed pair ("THE SESSION cannot do it:
  frame-create is link-renamed there and vs.memstat/lap! is not served"). The compiled
  route exists (`vs compile` against the installed pair); the session route does not.
  Not a tooling gap — a validate_in label the planner should read as probe-pair.
- **Exception 2 — the session route in general**: §2 step 1 ("THE SESSION per form for
  every core.vs row the dev image serves") and both banked plans' `validate_in: both`
  rows ride a dev image the box does not currently have: `vs/.work/dev/dev-image.wasm`
  predates U2.1's landing (LV's `depends_on`). The image must be re-made from U2.1's
  landed records before any session-first form work. Not a §1e row — a setup item for
  the planner (OD-6).
- **Exception 3 — F5p's mesh run is not a probe pair at all**: it validates on the mesh
  route (`cli_mesh` :3302 → transform.py :3330 → mesh host, 4 workers), which is also
  where B7's end-to-end lives. The pair route neither exercises nor can exercise it;
  the planner should schedule it as its own leg (U2.2-CHANGES §1c already lists it
  beside `pscr_agg_test`, not inside a pair).

All other probe-pair validations named in §1–§2 (door_tuple_test on pair 2, bytewin /
pscr_agg / line_view / canonical-form / fold tests on pairs 1–3, TUP's static
`dsl-port-gate` beside them) have their route whole once (i) and (ii) hold.

## Collisions

- **vs-wasm-leg is edited by this area alone** (§1a–§1d name no form in it; the brief's
  only leg row is §1e's), so there are no form collisions — instead the blast radius is
  total: the array edit changes `compile_cache_key()` for **every** compile, so all
  existing compile-cache entries on the box become unreachable the moment it lands
  (a one-time full-cache-miss cost, and the intended correctness fix: after it, a
  switch-set compile can never be served a default entry).
- **Self-test case 1 is self-referential** (:3374 builds `want` from `guest_env_args`):
  it stays green whether or not a name is missing from the array. See OD-4.
- **transform.py is shared with U2.4**: B1 and the remaining filewindow items are
  U2.4's (U2.2-CHANGES §0 item 4); B7's edit must stay inside `image_globals` + the
  report so U2.4 does not inherit a rewrite.
- **Pair-1 ordering**: §2 step 3 assembles pair 1 from CF, ARM, ST, F2, F4, LV, SPL
  _and_ the switch plumbing; F2/F4/LV's pair-1 validations consume the plumbing.
  The leg edit needs no mint, so "SW first within pair 1's assembly" costs nothing —
  but if the pair were run with an unedited leg, its switch-gated rows would read as
  passes (both settings identical). The planner should gate pair 1 on the
  set-switch `--print-argv` check.
- **The `.names` design rule (L05)**: transform.py deliberately does not rely on
  `.names` for kernel names (:986-988). OD-1 options B/C spend that rule; option A
  keeps it. F5p's kernel-side work (thread_word.vs / PSCR globals) is where option A's
  discipline would be enforced — a cross-area handshake, not a tooling-internal choice.

## Open decisions

- **OD-1 (B7 mechanism).** How does the transform learn that a global is `ThreadUnsafe_`?
  It currently selects by index alone (transform.py:283-297) and its only name channel,
  the `.names` sidecar, carries no kernel names by design (transform.py:986-988, L05).
  Options: **(A)** emitter discipline only — tier 2 never inlines a set of a
  `ThreadUnsafe_` global (loads or a bump-row call instead; fw2 amendment bullet 1),
  transform.py unchanged, the property carried by F5p's kernel work and the
  `globals_per_instance` backstop test; **(B)** transform.py gains a name channel
  (the kernel's name section or the link map, per fw2's amendment) and _excludes_
  `ThreadUnsafe_*` indices inside `image_globals`; **(C)** the same channel, but the
  transform _refuses_ (FATAL, like :292-295) when a `ThreadUnsafe_` index would enter
  `img`, surfacing an emitter bug at link time instead of silently excluding it.
  Evidence: fw2:207-211 names both the discipline and the report assertion; the
  assertion is impossible without the channel B/C must build; A alone leaves no
  mechanical tripwire at the exact seam B7 was found at.
- **OD-2 (VS_STAB_VEC reader).** No row at HEAD or in the change list says where
  `VS_STAB_VEC` is read; TUP's banked plan already flags it ("F5a decides where
  VS_STAB_VEC is read and where the promotion mode operand goes"). SW forwards the
  name regardless, but the done bar (§3 line 1: vanilla IDENTICAL under
  `VS_STAB_VEC=1`) is untestable until the planner assigns the reader — F5a
  (macros.vs) or the port are the candidates the record names.
- **OD-3 (VS_LINEVIEW read mechanics).** LV's banked plan flags it: "How the program
  reads VS_LINEVIEW at run time is not specified by any row." The brief fixes the
  values (`auto`/`force`, :1158-1159) but no row names the reading form (a
  `System/getenv` in LV's core door, on the VS_F1 pattern at analyzer.vs:3888, or a
  mode operand threaded from elsewhere). LV's to specify; SW forwards the value
  verbatim either way.
- **OD-4 (self-test strength).** The change list's checks for SW are `--print-argv
  compile` and `--self-test` case 1 — but case 1 builds its expectation from
  `guest_env_args` itself (vs-wasm-leg:3374), so it passes even if a name is missing
  from the array; only the set-switch `--print-argv` check catches an omission.
  Options: **(A)** accept the change list's checks as the row's whole test;
  **(B)** add a self-test case to the SW row (set `VS_F5`, assert `--env VS_F5=`
  appears in `--print-argv compile` output and that `compile_cache_key` changes),
  making the regression Unit 1 measured mechanically unrepeatable.
- **OD-5 (drivers ownership).** The banked drivers' `S=` (8 files) and ab.sh's `V=`
  point at the stopped session's scratchpad and home. Options: **(A)** the tooling
  lane repoints once and banks an adjusted driver set for U2.2 (row DRV above);
  **(B)** the successor/coordinator repoints as setup before dispatching lanes;
  **(C)** each lane repoints for itself. Every probe-pair validation in the unit
  rides on pair.sh, so (C) re-derives the same fix six times.
- **OD-6 (dev image).** The session route (§2 step 1; both banked plans'
  `validate_in: both` rows) needs a dev image re-made from U2.1's landed records —
  the box's `vs/.work/dev/dev-image.wasm` predates the landing (LV's `depends_on`).
  Not a §1e row; the planner must schedule the remake before any session-first form
  work, or the `both` rows silently degrade to pair-only.

## depends_on / blocks / files_owned / risks / first_steps

- **depends_on**: nothing upstream for SW (it is the upstream). B7's fixture end-to-end
  depends on F5p landing the `ThreadUnsafe_THW_PSCR_*` globals (the backstop check is
  NOT-YET until they exist). DRV depends only on the successor naming its scratch root.
- **blocks**: every switch-gated row in §1a–§1d (see the dependency table); probe
  pair 1's F2/F4/LV validations; the done bar's switch lines (§3: VS_TUPLE/VS_STAB_VEC
  identity, VS_F5_TRACE tier-2, the VS_F6=0 and VS_F6_FWD observables); F5p's mesh leg
  is blocked on B7's OD-1, not on SW.
- **files_owned**: `vs/scripts/vs-wasm-leg` (array :1557, header list :377-381);
  `vs/wasm-threads/transform.py` (`image_globals` (:267-297) + report only, per OD-1); a new B7
  fixture under `vs/wasm-threads/tests/`; the repointed driver copies if OD-5 picks (A).
- **risks**: a typo'd name in the array fails silently in both directions (an unlisted
  switch is ignored; a misspelled one forwards a variable nothing reads) — the
  set-switch `--print-argv` check per name, all nine, is the only cheap net until OD-4
  is settled; the cache-key change invalidates the box's compile cache once, at
  landing; a `ThreadUnsafe_` global whose name never reaches any channel the transform
  can read makes OD-1 options B/C unimplementable as written — the fixture must be
  built against the real linked module's WAT, not only a synthetic one, before the
  planner commits to B or C.
- **first_steps**: (1) write the nine names into the array + header list; run
  `--print-argv compile` once per switch with the switch set, and `--self-test`.
  (2) Build the B7 fixture against a synthetic module and against one real mesh-linked
  module's WAT, to prove which name channel (if any) exists — that result decides
  OD-1's feasibility before the planner rules. (3) Repoint the drivers (per OD-5) and
  prove pair.sh on the unchanged tree.
