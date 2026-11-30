# Suites for the -e entry (VS_TEST_TIMEOUT=300)

- Before the 3:57 PM ET box restore, on the native front (/workspace/vs-e-cache @ 20f08ffcd0):
  - `vs test main_test` (VS_ENGINE=wasmtime): 228 passed, 6 failed. That is 2 more FAILs than Batch C's 275/4 on its own tree. The clean-base run that would have attributed them was in flight when the box went down, and its log is lost, so it is NOT known whether the extra 2 come from this change.
  - test/eval-parity/run (the `vs -e` / `vs eval` bank), with the native `vs`: in progress, no SAME/DIFF line seen in the rows read before the restore; the log is lost.
- After the restore, the box has no sqlite3.h and no java, so aot/build.c cannot build vs-load or the module compiler: there is no native front here, and the -e entry cannot be exercised.
  - `vs test -v main_test`, VS_ENGINE=wasmtime, cold caches, load 82-98: WALLED on both this branch and the clean base 6aff6fd6b5. Both failed the same way (compile rc 124, the suite's 600 s compile bound) after 657 s (07-main_test-fix.txt, 07-main_test-base.txt). Two failures the same way, so this stops here.
- Still owed: main_test and eval-parity on a box with the native toolchain, with the same run on 6aff6fd6b5 beside them.
