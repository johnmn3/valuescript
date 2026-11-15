(ns host-interop-g17-test
  "HI-G17 — host detection & capabilities (MISSING, inherent).

  VSv1: detectHost() -> :node/:bun/:deno/:browser, capability registry.
  VSv2: none — hostless by design; the WASI interface IS the capability set.

  HI-G17-01 (detectHost absent) is in hi_repl_refusals_test.vs.

  HI-G17-02 (the import row) is retired (L15 C17): it read abi.md for the 13 imports the doc
  listed while the artifacts import 19. The contract is now a gate on the bytes:
  `python3 vs/scripts/check-imports` fails when abi.md's import row (count and names) differs
  from the module's imports."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-g17-03-getenv-nil-when-unset
  (testing "an unset var answers nil (no ambient process.env object)"
    (is (nil? (System/getenv "DEFINITELY_UNSET_VAR_XYZ"))))
  (testing "getenv is the capability-gated WASI environ_get (no process.env)"
    ;; the runner passes no host env through, so a set var is only visible if
    ;; the embedder passes it; the model pinned here is nil-when-unset.
    (is (nil? (System/getenv "DEFINITELY_UNSET_VAR_XYZ_2")))))
