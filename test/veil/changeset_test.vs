(ns veil.changeset-test
  "Phase 1 gate tests for veil.changeset." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.text :as t]
            [veil.changeset :as cs]))

;; ── Helpers ────────────────────────────────────────────────────────

(defn apply-and-check
  "Apply a simple change to a string, return result string."
  [doc-str from to insert-str]
  (let [doc (t/text-from-string doc-str)
        change (cs/simple-change (t/text-length doc) from to insert-str)
        result (cs/apply-changeset change doc)]
    (t/text->string result)))

;; ── Construction (T-1-01 to T-1-04) ───────────────────────────────

(deftest t-1-01-empty-changeset
  (let [cs (cs/empty-changeset 10)]
    (is (= 10 (:old-length cs)))
    (is (= 10 (:new-length cs)))))

(deftest t-1-02-single-insertion
  (let [c (cs/simple-change 10 5 5 "abc")]
    (is (= 10 (:old-length c)))
    (is (= 13 (:new-length c)))))

(deftest t-1-03-single-deletion
  (let [c (cs/simple-change 10 3 7 "")]
    (is (= 10 (:old-length c)))
    (is (= 6 (:new-length c)))))

(deftest t-1-04-replacement
  (let [c (cs/simple-change 11 6 11 "earth")]
    (is (= 11 (:old-length c)))
    (is (= 11 (:new-length c)))))

;; ── Position Mapping (T-1-05 to T-1-10) ───────────────────────────

(deftest t-1-05-map-before-insertion
  (let [c (cs/simple-change 10 5 5 "abc")]
    (is (= 3 (cs/map-pos c 3)))))

(deftest t-1-06-map-after-insertion
  (let [c (cs/simple-change 10 5 5 "abc")]
    (is (= 10 (cs/map-pos c 7)))))

(deftest t-1-07-map-at-insertion-assoc-before
  (let [c (cs/simple-change 10 5 5 "abc")]
    (is (= 5 (cs/map-pos c 5 -1)))))

(deftest t-1-08-map-at-insertion-assoc-after
  (let [c (cs/simple-change 10 5 5 "abc")]
    (is (= 8 (cs/map-pos c 5 1)))))

(deftest t-1-09-map-inside-deletion
  (let [c (cs/simple-change 10 3 7 "")]
    ;; Position 5 is inside deletion [3,7) → maps to 3
    (is (= 3 (cs/map-pos c 5)))))

(deftest t-1-10-map-after-deletion
  (let [c (cs/simple-change 10 3 7 "")]
    ;; Position 8 → 8 - 4 (deleted 4 chars) = 4
    (is (= 4 (cs/map-pos c 8)))))

;; ── Application (T-1-11 to T-1-12) ────────────────────────────────

(deftest t-1-11-apply-insertion
  (is (= "hello world" (apply-and-check "helloworld" 5 5 " "))))

(deftest t-1-12-apply-deletion
  (is (= "hllo" (apply-and-check "hello" 1 2 ""))))

(deftest t-1-13-apply-replacement
  (is (= "hello earth" (apply-and-check "hello world" 6 11 "earth"))))

(deftest t-1-14-apply-insert-at-start
  (is (= "prefix hello" (apply-and-check "hello" 0 0 "prefix "))))

(deftest t-1-15-apply-insert-at-end
  (is (= "hello suffix" (apply-and-check "hello" 5 5 " suffix"))))

;; ── Inversion (T-1-16 to T-1-18) ──────────────────────────────────

(deftest t-1-16-invert-insertion
  (let [doc  (t/text-from-string "hello")
        c    (cs/simple-change 5 5 5 " world")
        inv  (cs/invert c doc)
        doc2 (cs/apply-changeset c doc)
        doc3 (cs/apply-changeset inv doc2)]
    (is (= "hello" (t/text->string doc3)))))

(deftest t-1-17-invert-deletion
  (let [doc  (t/text-from-string "hello world")
        c    (cs/simple-change 11 5 11 "")
        inv  (cs/invert c doc)
        doc2 (cs/apply-changeset c doc)
        doc3 (cs/apply-changeset inv doc2)]
    (is (= "hello world" (t/text->string doc3)))))

(deftest t-1-18-invert-replacement
  (let [doc  (t/text-from-string "hello world")
        c    (cs/simple-change 11 6 11 "earth")
        inv  (cs/invert c doc)
        doc2 (cs/apply-changeset c doc)
        doc3 (cs/apply-changeset inv doc2)]
    (is (= "hello world" (t/text->string doc3)))))

;; ── Composition (T-1-19 to T-1-21) ────────────────────────────────

(deftest t-1-19-compose-identity
  (let [c   (cs/simple-change 5 2 2 "X")
        id  (cs/empty-changeset 6)  ;; doc after c has length 6
        composed (cs/compose c id)]
    (is (= (:old-length c) (:old-length composed)))
    (is (= (:new-length c) (:new-length composed)))))

(deftest t-1-20-compose-two-insertions
  (let [doc (t/text-from-string "ac")
        c1  (cs/simple-change 2 1 1 "b")   ;; ac → abc (len 3)
        c2  (cs/simple-change 3 3 3 "d")   ;; abc → abcd (len 4)
        composed (cs/compose c1 c2)
        result (cs/apply-changeset composed doc)]
    (is (= "abcd" (t/text->string result)))))

;; ── OT Mapping (T-1-22 to T-1-25) ─────────────────────────────────

(deftest t-1-22-map-non-overlapping
  ;; A inserts at pos 0, B inserts at pos 5 (on a 10-char doc)
  (let [a (cs/simple-change 10 0 0 "X")
        b (cs/simple-change 10 5 5 "Y")
        a' (cs/cs-map a b)]
    ;; A' should still insert X but at adjusted position
    (is (= 12 (:new-length a')))))

(deftest t-1-23-map-concurrent-insert-same-pos
  ;; Both insert at position 3
  (let [a (cs/simple-change 5 3 3 "A")
        b (cs/simple-change 5 3 3 "B")
        a' (cs/cs-map a b)
        b' (cs/cs-map b a true)]
    ;; After mapping, both should produce valid changesets
    (is (some? a'))
    (is (some? b'))))

(deftest t-1-24-map-over-empty
  (let [a  (cs/simple-change 5 2 3 "XY")
        id (cs/empty-changeset 5)
        a' (cs/cs-map a id)]
    (is (= (:old-length a) (:old-length a')))
    (is (= (:new-length a) (:new-length a')))))

(deftest t-1-25-empty-changeset-identity
  (let [doc (t/text-from-string "hello")
        id  (cs/empty-changeset 5)
        result (cs/apply-changeset id doc)]
    (is (= "hello" (t/text->string result)))))
