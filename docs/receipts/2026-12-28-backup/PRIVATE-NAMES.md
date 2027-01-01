# Private functions with one name in two files

**What is wrong.** Two files that each hold a `letfn` (or a `defn` inside a branch). A program that requires both can run
the first file's function where the second's is meant. `test/hosts/private-names`: `:a1 :a2 :a1 :b2` instead of
`:a1 :a2 :b1 :b2`, exit 0, so nothing tells the user. A second form of it: a function put in above the `letfn` makes the
next `vs run` lose the old record (`RECORDS-LOST`) and the program does not start.

**Where it comes from. Two pieces, and the second is not on `main`.**

1. `lf_name` and `hb_lift` in `src/vs/kernel/wasm/program_runtime.vs` name such a function by the address of its node in
   the compiler's memory. This is on `main` 958fa00a9e2 and the same text at a9cc1fa80bf. An address tells names apart
   within one compile session only.
2. a9cc1fa80bf (2026-12-19, K6 branch) changed `run-incremental` in `src/vs/main/run.vs`: a program's required files keep
   their own records, so one program can be put together from the records of several sessions. Two sessions can use one
   address, so two functions get one name, and the link keeps one of them. Before that commit, and on `main`, a program
   that requires files is compiled whole, in one session.

**On `main`: yes, in one file (measured 2026-12-29).** This file said no. `main` keeps a record per definition of the program file
itself from one launch to the next. A function added, then another one replaced: the new function answers the kept one's
value, `:a1 :a1` instead of `:a1 :b1`, exit 0. The release candidate of that day does the same.
`docs/receipts/2026-12-28-private-names/README.md`, "one file, edited"; `test/hosts/private-names/replaced.vs`.

**On `main`, over two files: no.** `git merge-base --is-ancestor a9cc1fa80bf origin/main` says it is not an ancestor. Measured 2026-12-28 on
958fa00a9e2 as a user has it: both files `:a1 :a2 :b1 :b2`; a function put in above, second start, `:a1 :a2 :b1 :b2`; the
same in one file `:a1 :a2`; all exit 0. Those edits did not make two addresses meet.

**On our branches: yes.** a9cc1fa80bf is in `claude/dreamy-meitner-3h03ct`, and its change is in this backup line. The red
run (2026-12-28) was on the installed pack of 3ecb5486b. a9cc1fa80bf itself was not run: whether it already answered wrong
that day is not known.

**The fix** is in the source since the commit that adds `docs/receipts/2026-12-28-private-names` (its README has the test
before and after). `g2x/pair/s/3-private-ord.patch` here is the first version, which trapped in a compiler pair and still
lost a record after an edit. No pair is built from the fix yet. No front that keeps records per file may land without it.

The fix is two kernel files, `program_runtime.vs` and `boot.vs`. Alone on `main` 958fa00a9e2 it is 181be57c9, on
`claude/dreamy-meitner-3h03ct-backup-private-names-on-main` (2026-12-29).
