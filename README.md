# Onboarding: John Newman's 1BRC / ValueScript landing lane

You're taking over the 1BRC lane on ValueScript (VS) for John Newman (GitHub johnmn3; times in ET). The job is getting finished engine and toolchain work **onto main** of johnmn3/valuescript, through the current release procedure, with nobody holding your hand. "Landed" means on main as a fast-forward. Nothing else counts.

## What you're paid to deliver
Four lanes, each to main:
1. **Maintenance (+CF):** closest to done. Branch `grok/maint-landing-1207c` (bbcb40f327f). Release 0.9.5.5 is five deltas over base 0.9.5 (503c5facaf94d0e8): vs.analyzer, vs.core, vs.jit-wasm, vs.kernel.wasm.boot, vs.kernel.wasm.program-runtime. The linux pack built on the box passed a fresh-clone zero-compile gate at 12:46 PM ET on Dec 7: 31 pass, 1 known fail (detranspile), 1 skip. The darwin pack comes from CI run 47873985733. Remaining steps: pin both hosts, check-pin, push HEAD:main as an FF, push the mirror, read it back, mailbox note. STATE file: `/workspace/maint-landing-logs/STATE`.
2. **Cohost K6 + sql:** branch `grok/k6-sql-main1207` (worktree `/workspace/k6-land6`). Pair 922cda090fbd1fd1 is landed in-tree and passed the speed gate at 1.00; tests match main's baseline. Remaining steps: cohost mint, checks, tier 2, cut deltas on 0.9.5, packs, pin, mirror, FF main. STATE: `/workspace/k6-land-logs/STATE.txt`.
3. **T7, thin LTO through clang.wasm:** branch `grok/t7-thin-lto-1207`. STATE: `/workspace/t7ab-work`.
4. **Q7, native first when cheap:** branch `grok/q7-native-first-1207`. STATE: `/workspace/q7-logs`.

When all four are on main, report once: main shas, release ids, pins, and the T7 and Q7 numbers. Save any questions for that report.

## The procedure (read these first)
- `docs/release/RELEASE-MODEL.md` and `docs/procedure.md` §1a on main.
- `bin/vs hydrate` and `bin/vs release cut --each | check | status | push | pull | refreeze | base`. Cut deltas on the current base.
- `bin/vs release push` goes to origin. Push again with `VS_RELEASE_REMOTE=https://github.com/SeniorCareMarket/valuescript` for the mirror. CI build-and-pack pulls the release tool from the mirror, so push the mirror **before** dispatching packs.
- The engine-prebuilt source key (check-pin.sh `src_key`) includes .github and excludes release/. Any push that changes the key rebuilds both packs, so push nothing to a branch while its packs are running. Dispatch both hosts in one CI run, since runs queue per ref.
- Each engine-source change lands in ONE commit carrying both pins (linux-x86_64, darwin-aarch64). Every launcher path must stay zero-compile, verified on a fresh clone.
- Main moves often (other seats). Merge origin/main into a **new** branch name, union analyzer cutoff lists on conflict (`/workspace/k6-land-logs/union-cutoffs.py`), and check whether the merged commits touch src_key before re-dispatching CI.

## Box rules
- Everything runs on the box (8-core Xeon, 16 GB), never on John's Mac.
- Jobs over 60 s take `/workspace/bigjob.lock` (flock) and run detached with a log. Priority goes maintenance, then K6, then T7/Q7. Time limits and price guards kill lands, links and speed gates under load, so don't stack heavy jobs.
- Use a private XDG_CACHE_HOME per lane. Never kill a pack mid-compile: it leaves corrupt object dirs.
- Clean scratch builds, clones and data as you go.
- Write STATE after every step, and keep tool calls short so an interruption costs nothing.

## Hard rules from John
- You're authorized to push everything yourself, main (FF only) and the mirror included. Don't wait for approval cards; he never sees them.
- Never force-push, never tag. Never touch release/vs or scripts/vs-wasm-leg.
- Never run session-start.py, records.py, pmint2.py or byform-*. The one exception is byform-link pair production under VS_DECOMMISSIONED_FLOW=1, and only if needed.
- No model identifiers in commits. Source-only commits.
- Fix bugs at their producer. If the same failure happens twice, stop and take another route.
- Never invent blockers. Branches, receipts and other lanes' output are not blockers; pull them and build. The only real blockers: something that exists nowhere, a genuine merge conflict, or a decision that's John's alone.
- Don't ask him go-ahead questions mid-work. Very short replies, no question cards, and report landings, not process.

## Known open item
The compiler traps "unreachable" on an integer literal larger than a long with no N suffix (`bin/vs -e '(str 18446744073709551616)'`). The cohost shim was worked around with an N; the producer fix in the reader/compiler is still owed.
