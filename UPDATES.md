## compiled-hosts — 2026-11-28 21:07 ET
Lane: Wave 3 / W3-C PREP — rules_vs core (vs_library rule, persistent worker, @deps bridge, key-equality harness)
Gate: worker prototype serves two WorkRequests from one process (pid evidence filed); rule prototype emits artifact + manifest stub on a fixture namespace; @deps bridge renders the fixture's deps; key-equality harness runs against §3.3-spec keys and reports the comparison shape · not done
Moved: none (stopped at step zero; this branch was created off db4f8f9826 only to carry the question)
Evidence: git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/zealous-lamport-t99phl -> db4f8f98266c59265d7457b0a956b46f9ab2db7c (brief expects f739af1e27); refs/heads/claude/bazel-w1-keys -> absent
Next: once answered, read IMPL-PLAN §3.3/§3.5/§3.7 and the §5 Wave 3 row, then prototype the persistent worker (two WorkRequests, one pid). Venue is the box at /workspace/bazel-vs-impl/lanes/rules-vs/
Blocked: step zero. The base tip differs, and the plan inputs are missing: ~/workspace/bazel-vs-impl/IMPL-PLAN.md, briefs/W3-C.md and ~/workspace/research_notes/bazel-rules-clojure-scoping-20261128-1740/report.md are not on the box (find / -name IMPL-PLAN.md finds no bazel-vs-impl copy)
QUESTION: (1) May W3-C use base db4f8f98 (f739af1e + 1 docs-only commit, docs/chicory-selfhost/C7-STATUS.md)? (2) Where do IMPL-PLAN.md, the W3-C brief and the rules_clojure scoping report live? Please give a repo and branch, or paste them here.
