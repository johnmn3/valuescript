;; scan16_rung_test.vs — rt-scan16 IN THE RUNG (W9 Phase F, op 69). rt-scan16 answers the smallest i in [ws, we) whose
;; byte at (base + i) is C, else we (core.vs, the semantic reference). In a frame whose four operands are rung longs the
;; call is not a call: the UNI frame's backend (wasm/backend.vs d-rung-scan16) or the byte emitter's twin (jit_wasm.vs
;; w5-emit-rung-scan16) writes the 16-byte vector scan inline — the vector loop, the overlapping final window when the
;; window is at least 16 long, else the scalar finish.
;;
;; Pins the 2026-12-04 fix of the backend's twin: d-rung-scan16 named the emitter's call-arg without its namespace and put
;; the operands' IR nodes where their emitted forms belong, so the backend could not frame an op-69 root and every such
;; root fell to the byte emitter (check-dsl-backend-reuse QUALIFIED). The answers are the reference's either way; the rows
;; below put a match in the vector loop, in the overlap window and in the scalar finish, and none at all, so a wrong
;; frame reads here.
;;
;; gaps: SIMD-LINK-1 · constraints: a program body may carry the 0xfd prefix — boot.vs lk_scan and lk_kscan (THE HOIST's
;; memory-0 count, whose keyed twin has no v128 leg) decode it, or neither emitter inlines the vector scan in a program's frame
;;
;; RED BY DESIGN (measured 2026-12-04): `bin/vs compile` exits 81 — `an opcode or section the rewriter does not know` —
;; on the landed pair ce42d7d8ed8610d0 and on the pair before it, 001bb6370871757b: whichever frame writes the vector
;; scan (the backend's d-rung-scan16 now, the byte emitter's twin before), the program's body carries it and the link
;; refuses the prefix. It moves to test/vs/ with the landing that closes SIMD-LINK-1.
;;
;; A string leaf's bytes start 24 bytes past its address (the leaf header; program_runtime.vs's fragment tests read
;; `:offset 24+k`). Every operand is a long by construction ((long …) at the let, the loop's own counters), so the call
;; sits in a rung.
(ns scan16-rung-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn count-byte
  "how many bytes of s equal c, found by stepping rt-scan16 from each hit"
  [s c]
  (let [base (long (+ (vs.core/rt-addr s) 24))
        n (long (vs.core/rt-text-bytes s))
        c (long c)]
    (loop [i 0 hits 0]
      (if (>= i n)
        hits
        (let [j (vs.core/rt-scan16 base i n c)]
          (if (< j n) (recur (inc j) (inc hits)) hits))))))

(defn first-byte
  "the first index of byte c in s at or past ws, else the byte length"
  [s ws c]
  (let [base (long (+ (vs.core/rt-addr s) 24))
        n (long (vs.core/rt-text-bytes s))
        ws (long ws)
        c (long c)]
    (vs.core/rt-scan16 base ws n c)))

(def s40 "abcxefghijklmnopqxstuvwxyz0123456x89abcx")   ;; 40 bytes, x (120) at 3 17 23 33 39

(deftest scan16-finds-each-match
  (testing "matches in the vector loop and the final window"
    (is (= 40 (count s40)))
    (is (= 5 (count-byte s40 120)))
    (is (= 3 (first-byte s40 0 120)))
    (is (= 17 (first-byte s40 4 120)))
    (is (= 33 (first-byte s40 24 120)))
    (is (= 39 (first-byte s40 34 120))))
  (testing "no match answers the window's end"
    (is (= 0 (count-byte s40 36)))
    (is (= 40 (first-byte s40 0 36)))))

(deftest scan16-short-windows
  (testing "a window under 16 bytes takes the scalar finish"
    (is (= 2 (first-byte "abcdef" 0 99)))
    (is (= 6 (first-byte "abcdef" 0 122)))
    (is (= 1 (count-byte "abcdef" 102))))
  (testing "exactly 16 bytes, the match last"
    (is (= 15 (first-byte "0123456789abcdeZ" 0 90))))
  (testing "an empty window answers its start"
    (is (= 0 (count-byte "" 97)))
    (is (= 6 (first-byte "abcdef" 6 97)))))
