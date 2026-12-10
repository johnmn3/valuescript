;; vs-test-timeout: 60
(ns lpy-determinism-test
  "W4-B: the box determinism proof for the miniature Python dep. The harness
   compiled mini_paths.py + mini_util.py twice, in different directories and
   source orders, under wasm CPython 3.13.18 + wasmtime. This test asserts
   the checked-in proof: both unit digests are present and equal. New
   namespace: no records."
  (:require [clojure.test :refer [deftest is testing]]))

(def proof-path "docs/bazel-lanes/w4-basilisp/determinism-proof.edn")

(def expected-unit
  "sha256 of the canonical (logical-path, hash-based-pyc-digest) records,
   independent of compile order."
  "d4283cbc66a7ef3c462bbb29d39c6ca9275939a1225c77caed4e85b04a2d0c18")

(def expected-runtime
  "Box rehearsal python.wasm sha256 (W3-D / this lane). Not a venue CAS digest."
  "739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00")

(deftest proof-file-exists-and-reads
  (testing "the checked-in determinism proof is EDN and records a successful equal pair"
    (let [p (read-string (slurp proof-path))]
      (is (map? p))
      (is (true? (:equal p)))
      (is (string? (:unit-digest-a p)))
      (is (string? (:unit-digest-b p)))
      (is (= (:unit-digest-a p) (:unit-digest-b p)))
      (is (= expected-unit (:unit-digest-a p)))
      (is (= expected-unit (:unit-digest-b p)))
      (is (= expected-runtime (get-in p [:runtime :sha256])))
      (is (= "3.13.18" (get-in p [:runtime :version])))
      (is (= "wasm32-wasip1" (get-in p [:runtime :platform])))
      (is (= "wasmtime" (:engine p)))
      ;; the proof is a receipt of its run (2026-11-29): its orders name the fixtures where they lived then,
      ;; test-fixtures/…, before the 2026-12-04 cleanup moved them under test/. The receipt is not rewritten; the test
      ;; reads what it records and checks that the two files it names are still the fixtures, at their home today.
      ;; MEASURED before (pair 10ff4acd03427411, the landing's named tests, 2026-12-08 4:30 PM ET): 11 passed, 2 failed —
      ;; these two asserts expected test/fixtures/… while the receipt says test-fixtures/… (8 occurrences; main
      ;; 49a4d2467ce holds the same test and receipt)
      (is (= ["test-fixtures/build/mini/py/mini_paths.py"
              "test-fixtures/build/mini/py/mini_util.py"]
             (:order-a p)))
      (is (= ["test-fixtures/build/mini/py/mini_util.py"
              "test-fixtures/build/mini/py/mini_paths.py"]
             (:order-b p)))
      (is (every? (fn [f] (string? (slurp (str "test/fixtures/build/mini/py/" f))))
                  ["mini_paths.py" "mini_util.py"])))))
