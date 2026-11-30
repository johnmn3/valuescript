# Perf unit TD-8: jar execution points (scoreboard rows 16 and 18), teavm-driver

This is from the Coordinator reply of 2026-11-30 5:15 AM ET. It replaces cohost's assignment.

The work is to measure the miniature jar and fib at three points: in-VS, wasmtime, and the JVM through the endive
JIT cache (endive 1.2.0 from Maven Central).

Receipts must give the machine, load, commit, command, three processes, and the median and spread. Rows go to
Perf-C's mailbox, perfc/coordinator-updates.

The branch was cut from integration `claude/zealous-lamport-t99phl` @ 9c8cd10153, with
`claude/bazel-w7-jvm-runner` @ e2a6e87a95 merged in for the runner.

Status: branch cut; row definitions and measurement in progress.
