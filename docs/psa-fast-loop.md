# PSA — use the fast loop. The relink-per-change flow is decommissioned.

**From 2026-11-18, every ValueScript change is developed on THE FAST LOOP (`docs/procedure.md` §1).** The old flow —
edit, mint the whole file, relink a dev image, run a fresh process per probe — is decommissioned, and the tools now
say so.

## What to do

One session in the landing's dev image, for the whole lane:

1. **Start it once.** `python3 toolchain/session-start.py serve` (interactive) or `… exec <cmd>…` (batch). Records
   are installed, not recompiled.
2. **Per edit:** change the form in its file (`vs src!`), send the form as one `eval` (with `(in-ns '<ns>)` first,
   and `(declare …)` for any sibling the session has not compiled) plus a call of it. The form loads into the RUNNING
   image; its `R` row answers the new body. Callers are not recompiled: they reach the new body through its Var.
3. **Test** with the form's own tests (`vs test <pattern>`), nothing wider.
4. **Harvest:** `python3 toolchain/session-start.py harvest <path>=<logical>` writes the edited file's records
   through the session — about ten times faster than minting the file, and the same records (below). CORRECTION
   (2026-11-18, after midnight): the first version left a caller that INLINES an edited form with its old body and
   re-stamped it, so the check read clean (prog--seq after a prog-h-jview edit); the harvest now recompiles every
   caller built against an edited form (its closure, over the session's namespaces) and adds any file one lives in.
   `records.py check vs/records` must read `stale 0 · doubled 0`.
5. **Commit** the edited source and its changed records together. Push small.

## What it costs — measured

| step                                                            | price                              | source                                                                                                                                                                                                                                                                |
| --------------------------------------------------------------- | ---------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| one fast-loop edit (compile + load + call)                      | **0.556 s**                        | `toolchain/prices.tsv` `t-edit` (`toolchain/fast-loop` receipt)                                                                                                                                                                                                       |
| the same, on tonight's landed pair (`ca4b4b5cd`, its dev image) | **0.09–0.95 s, typically ~0.22 s** | `toolchain/fast-loop`, 2026-11-18 11:25 PM ET: `FAST-LOOP: 30/30 right · T-edit max 952 ms · 30 under 1000 ms · 0 traps/X rows -> GREEN`, the whole 30-edit run 31 s with session start (measured while another job ran)                                              |
| a dependent recompiled                                          | 0.039 s                            | `prices.tsv` `t-dep`                                                                                                                                                                                                                                                  |
| relinking a dev image (the old flow, per change)                | 347 s                              | `prices.tsv` `link`                                                                                                                                                                                                                                                   |
| minting a whole file (`core.vs`)                                | 227.5–247 s                        | measured 2026-11-18 on this box (`mint1.sh`), `prices.tsv` `mint-file` 234.5 s                                                                                                                                                                                        |
| harvest through the session (`core.vs`)                         | **22.3 s**                         | measured 2026-11-18: the edited form's record and stamps byte-equal to the file mint's; check stale 0 · doubled 0. The mint also rewrites 2,570 `cutoff=` evidence lines and 18 `pos` tables of forms nobody edited; the harvest leaves unchanged records as they are |
| a records-only landing                                          | 786 s                              | `prices.tsv` `landing-records`                                                                                                                                                                                                                                        |

The macro lane (2026-11-17/18) is the cautionary tale: twelve dev-image relinks (~70 minutes of linking) and about
nine 23-minute whole-program runs, where the fast loop's answer per edit is under a second.

## What is now refused

- **`toolchain/byform-link` with `BYFORM_LINK_POLICY=redef` over a records tree that differs from the shipped
  pair's source commit** prints `DECOMMISSIONED: this is being decommissioned - use the fast path.` and exits 4. The
  dev image is linked once per landing, over the landed records — never per change. `VS_DECOMMISSIONED_FLOW=1`
  overrides; name the reason in the commit that uses it. (`vs run`'s own macro image — linked once per builder and
  records state for a program that defines macros — is exempt.)
- **`toolchain/mint-records --into-existing <path>=<logical>…`** — a lane's harvest by file mint — prints the same
  notice with the exact `session-start.py harvest` command to run instead, and exits 4. A landing's re-mint (`core`,
  `universe`, a family) is untouched. Same override.

## What is not on the fast loop (unchanged)

A kernel port (`boot.vs`, `slab_io.vs`, `vars.vs`, `program_runtime.vs`, `closures.vs`), a macro or emitter rule
other code is compiled from, and a form the session refuses (`E` row) or the loader refuses (`X` row) take a probe
pair (`:direct` link, about 6 min) or the landing. A program that defines its own macros runs through THE SESSION
anyway (`vs run`).

## Releases

A landing (`docs/procedure.md` §3) is still the pair production: linkstream → `byform-link` → `byform-land` → copy
the nine files → the change's own tests. It is not part of a lane.
