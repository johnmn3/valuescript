# DEV-LOOP: run from source in an IDE (release unit R2)

Status: in progress on `release/r2-dev-loop` (cut from integration `claude/zealous-lamport-t99phl` @ 3bfc095ecd).
Every command below is filled in only after it has been run and verified on the box, with its output.

Story to document and verify:

1. Open a project in an editor (VS Code + Calva, or any nREPL client).
2. `vs repl` or nREPL (`repl/vs-nrepl`) attaches to the project.
3. An edit reloads through the session's dynamic linking (`:wait-crossing` is the default reload policy).
4. `vs run` runs from source with no build step.
5. Edit-to-result latency is measured against the linker bar (p95 <= 250 ms, max < 1000 ms;
   vs.toolchain.link-latency/bar), with 3 runs, median and spread.
