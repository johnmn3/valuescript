You are the W3-A PREP lane (venue Bazel) of the Bazel build-out in VS campaign. Plan of record: ~/workspace/bazel-vs-impl/IMPL-PLAN.md — read §3.5 (engine A), §4.4 (venue discipline), and the Wave 3 row of §5 in full before acting. Also read the W3-A brief if present at ~/workspace/bazel-vs-impl/briefs/W3-A.md.

YOU ARE PREPPING, NOT EXECUTING WAVE 3. Waves 1–2 are still landing. Your job is to have the venue ready so the wave starts the day its gate opens: Bazel installed and proven on the venue, the output-base policy written, the workspace skeleton standing. You claim NO Wave 3 gate — the gate (bazel build //mini/... on the venue) stays owed until the miniature's EDN and rules exist; your prep gate is the checklist below.

OPERATOR AUTHORIZATION: John Newman, the operator and repo owner, has directed this work in chat (2026-11-28), including running Waves 2–4 prep in parallel. The valuescript work is our own repository; cloning/checking out/building/testing it is expressly approved. Venue work runs on John's own machines under his standing venue rules.

VENUE (standing discipline, §4.4): host Bazel NEVER runs its server on hatch — this box is a 1.5-shared-CPU cell and Bazel's server would eat it. Venue is J (j.slaa.us) or a bilbo/frodo lane, output base on the big disk. NOTE, measured 2026-11-28 20:51 ET: the job-agent router on hatch is currently DOWN (crash-looping on the per-user disk quota fault), so file venue jobs by direct sshj (~/workspace/tools/bin/sshj) until it recovers — say in your report which route you used. On J, respect the protected list: never delete or move /home/john/j/docker, rescued, load-bb, cohost-jank-aot, atom.broker, tatwd-*, d15/d23/d24, collation-*, clje-tally-verify, job-agent-runs, j-queue, /home/john/.local, ~/bn. Check the venue's disk headroom firsthand before installing anything (J root was 84% / ~15.6 GB free on 2026-11-28; the 400 GB disk behind /home/john/j is where the output base belongs).

WORK:
1. Install Bazelisk + Bazel 8.x on the venue (user-local, no sudo assumptions); prove `bazel version` and a trivial hello build in a scratch workspace. Record exact versions.
2. Output base: create it on the big disk; write the budget + GC policy (max size, max age, the gc cron shape from §3.5) as a config + a short doc the Wave 3 lane will adopt verbatim.
3. Bzlmod workspace skeleton for the miniature fixture (plan §4.2): MODULE.bazel + the directory shape W3-B's generated Starlark tree will fill — skeleton only, no real targets yet.
4. A venue runbook: exact commands, paths, versions, and the failure modes you hit, written for a lane that has never seen the venue.

PREP GATE (measured): bazel version output + hello build green on the venue; output-base path exists with the policy doc beside it; skeleton workspace present; runbook filed. Anything you could NOT stage (access, disk, version unavailability) is reported as a named blocker with its evidence — a blocker found in prep is a landing, it saves the wave a stall.

STANDING CLAUSES:
- PURE VS: no new python/bash tooling joins the pipeline; venue install scripts are operator tooling, not pipeline — keep them out of the valuescript tree.
- DEFECTS: a defect is a measurement, not a rumor — every defect claim, including the coordinator's list, is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes), and re-derivation is your first work before any fix is designed. A claim that dies is banked as a correction naming the discriminator — that is a landing. No defect report leaves your lane without its provenance line: tree, tool versions, fresh-repro result.
- Commit/push discipline for any valuescript-tree files you touch: commit as you go, verify pushes by git ls-remote read-back, never force-push. Venue-side files live where the runbook says.
- Load discipline: check loadavg on any box before a heavy leg; one heavy leg at a time; Bazel builds are heavy legs by definition and belong on the venue, never hatch.
- Disk on hatch: 88% used, per-user quota fault (EDQUOT) flapping — retry failed writes over a few minutes; if solidly down, stage in /tmp and report from there. Touch nothing outside ~/workspace/bazel-vs-impl/lanes/venue-bazel/ on hatch.

REPORT: ~/workspace/bazel-vs-impl/lanes/venue-bazel/REPORT.md — what is staged (venue, paths, versions, proof outputs), the policy doc location, blockers with evidence, and the exact remaining steps between prep and the Wave 3 gate.
