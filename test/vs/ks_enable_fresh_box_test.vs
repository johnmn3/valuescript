;; vs-test-timeout: 300
(ns ks-enable-fresh-box-test
  (:require [clojure.test :refer [deftest is]]))

;; A box minted UNDER the keystream (Act 5 U5.1 flip-trap lane, 2026-10-30). ks_enable_flip_test was intermittent on
;; BUILD 1's pair (tonight 5 pass / 9 run-trap): runtime.wasm, a committed input of every cut, was the plaintext build,
;; so `runtime_box_i32` stored a new box's payload raw. A box minted after the enable held plaintext inside a keyed
;; block and every keyed reader decrypted value XOR keystream — a garbage substring length (the trap), a runaway loop
;; (rc 124), or, after the disable's XOR, a garbage pass counter (`-1504519259 passed`). The keystream is random per
;; run (the page CIDs come from the boot salt), so the flip test's outcome was too; its values were wrong every run.
;;
;; This test makes the wrong value the assertion, so it fails on every run of a pair with the plaintext runtime and
;; passes on one whose runtime.wasm is the K1 build: the ints are computed at run time from a def (no literal can stand
;; in for them), boxed for the first time after the enable — one in the small-int table's range (< 4096), one past it
;; (the hashed cache) — and held in an atom and a vector, so a box block must exist and be read back. The enable is its
;; own top-level form (D5-16, as ks_enable_flip_test); the disable runs in the keyed deftest body, whose reads decide per
;; read, and the boxes minted under the keystream must read the same after it.

(def seed-text "keystream-fresh-box")

(def held (atom nil))

(def flip-on (js/kr.ks_enable (js/kr.blob_off "0123456789abcdef0123456789abcdef")))

(deftest a-box-minted-under-the-keystream-reads-back
  (is (= 1 flip-on))
  (is (= 1 (js/kr.ks_enabled)))
  (let [n (count seed-text)]
    (reset! held [(+ 3000 n) (+ 7000000 n)])
    ;; read back through the keystream: the payloads were written by runtime_box_i32 under it. `first` / `nth` of a
    ;; vector stay out of this window: under the keystream they reach vs.core/coll-first-rest / coll-nth-total, bodies
    ;; the cut keeps from the frozen pair (vs1_node.wasm) unlowered — a separate producer, named in the STATUS entry of
    ;; this test's commit — so this test pins runtime.wasm alone
    (is (= [3019 7000019] @held))
    (is (= 7000019 (second @held)))
    (is (= 7000020 (inc (second @held))))
    (swap! held conj (* 2 (second @held)))
    (is (= [3019 7000019 14000038] @held))
    ;; disable: the migration back to plaintext must leave every box minted under the keystream intact
    (is (= 1 (js/kr.ks_disable)))
    (is (= 0 (js/kr.ks_enabled)))
    (is (= [3019 7000019 14000038] @held))
    (is (= 3019 (first @held)))
    (is (= 14000039 (inc (nth @held 2))))))
