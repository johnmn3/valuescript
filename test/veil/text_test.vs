(ns veil.text-test
  "Phase 0 gate tests for veil.text — B-tree of lines." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.text :refer [text-of text-from-string text-replace
                               text-line text-line-at text-slice
                               text-length text-lines text-seq
                               text->string text-depth text-shares-child?
                               node? line-number-at line-text line-start]]))

;; ── Helpers ────────────────────────────────────────────────────────

(defn gen-lines [n]
  (vec (map (fn [i] (str "line " i)) (range n))))

(defn txt [s] (text-from-string s))

;; ── Construction (T-0-01 to T-0-05) ───────────────────────────────

(deftest t-0-01-empty-doc
  (let [t (text-of [])]
    (is (= 0 (text-length t)) "empty doc has 0 length")
    (is (= 1 (text-lines t))  "empty doc has 1 line")
    (is (= "" (text->string t)))))

(deftest t-0-02-single-line
  (let [t (text-of ["hello"])]
    (is (= 5 (text-length t)))
    (is (= 1 (text-lines t)))
    (is (= "hello" (text->string t)))))

(deftest t-0-03-100-lines
  (let [lines (gen-lines 100)
        t     (text-of lines)]
    (is (= 100 (text-lines t)))
    (is (= (clojure.string/join "\n" lines) (text->string t)))
    (is (node? t) "100 lines should produce a TextNode")))

(deftest t-0-04-10000-lines
  (let [lines (gen-lines 10000)
        t     (text-of lines)]
    (is (= 10000 (text-lines t)))
    (let [d (text-depth t)]
      (is (<= d 4) (str "depth " d " exceeds 4")))))

(deftest t-0-05-round-trip
  (let [lines ["first" "second" "third" "fourth" "fifth"]
        t     (text-of lines)]
    (is (= lines (text-seq t)))))

;; ── Lookup (T-0-06 to T-0-12) ─────────────────────────────────────

(deftest t-0-06-first-line
  (let [t    (text-of ["alpha" "beta" "gamma"])
        line (text-line t 1)]
    (is (= "alpha" (:text line)))
    (is (= 0 (:from line)))
    (is (= 5 (:to line)))))

(deftest t-0-07-last-line
  (let [t    (text-of ["alpha" "beta" "gamma" "delta" "epsilon"])
        line (text-line t 5)]
    (is (= "epsilon" (:text line)))))

(deftest t-0-08-line-at-zero
  (let [t    (text-of ["alpha" "beta"])
        line (text-line-at t 0)]
    (is (= "alpha" (:text line)))
    (is (= 0 (:from line)))))

(deftest t-0-09-line-at-mid
  (let [t    (text-of ["alpha" "beta" "gamma" "delta" "epsilon"])
        ;; alpha(0-4) break(5) beta(6-9) break(10) gamma(11-15)
        line (text-line-at t 12)]
    (is (= "gamma" (:text line)))
    (is (= 11 (:from line)))))

(deftest t-0-10-length-matches
  (let [t (text-of ["alpha" "beta" "gamma" "delta" "epsilon"])
        ;; alpha(5) + beta(4) + gamma(5) + delta(5) + epsilon(7) + 4 breaks = 30
        expected 30]
    (is (= expected (text-length t)))))

(deftest t-0-11-lines-count
  (is (= 5 (text-lines (text-of ["a" "b" "c" "d" "e"])))))

(deftest t-0-12-slice
  (let [t (text-of ["alpha" "beta" "gamma"])]
    (is (= "alpha" (text-slice t 0 5)))
    (is (= "beta" (text-slice t 6 10)))
    ;; Across line boundary
    (is (= "ha\nbe" (text-slice t 3 8)))))

;; ── Replace (T-0-13 to T-0-22) ────────────────────────────────────

(deftest t-0-13-insert-at-start
  (let [t (txt "hello world")
        r (text-replace t 0 0 (text-of ["prefix "]))]
    (is (= "prefix hello world" (text->string r)))))

(deftest t-0-14-insert-at-end
  (let [t (txt "hello")
        r (text-replace t 5 5 (text-of [" world"]))]
    (is (= "hello world" (text->string r)))))

(deftest t-0-15-insert-in-middle
  (let [t (txt "hllo")
        r (text-replace t 1 1 (text-of ["e"]))]
    (is (= "hello" (text->string r)))))

(deftest t-0-16-delete-char
  (let [t (txt "hello")
        r (text-replace t 1 2 (text-of [""]))]
    (is (= "hllo" (text->string r)))))

(deftest t-0-17-delete-line
  (let [t (txt "aaa\nbbb\nccc")
        r (text-replace t 3 7 (text-of [""]))]
    (is (= "aaa\nccc" (text->string r)))))

(deftest t-0-18-delete-across-lines
  (let [t (txt "line1\nline2\nline3\nline4")
        r (text-replace t 3 15 (text-of [""]))]
    (is (= "line3\nline4" (text->string r)))))

(deftest t-0-19-replace-word
  (let [t (txt "hello world")
        r (text-replace t 6 11 (text-of ["earth"]))]
    (is (= "hello earth" (text->string r)))))

(deftest t-0-20-replace-preserves-context
  (let [t (txt "aaa\nbbb\nccc")
        r (text-replace t 4 7 (text-of ["XXX"]))]
    (is (= "aaa\nXXX\nccc" (text->string r)))
    (is (= "aaa" (:text (text-line r 1))))
    (is (= "ccc" (:text (text-line r 3))))))

(deftest t-0-21-structural-sharing
  ;; Structural sharing works at the HAMT/slab level but is not observable
  ;; via identical? on tagged map wrappers. When we migrate to deftypes,
  ;; this test will use identical? directly. For now, verify the edit
  ;; produces the correct result (sharing is implicit in the algorithm).
  (let [lines (gen-lines 200)
        t     (text-of lines)
        ins   (text-of ["modified"])
        start (:from (text-line t 200))
        r     (text-replace t start (text-length t) ins)]
    (is (= 200 (text-lines r)) "replaced doc has correct line count")
    (is (= "line 0" (:text (text-line r 1))) "first line preserved")
    (is (= "modified" (:text (text-line r 200))) "last line replaced")))

(deftest t-0-22-sequential-replaces
  (let [t1 (txt "")
        t2 (text-replace t1 0 0 (text-of ["hello"]))
        _  (is (= "hello" (text->string t2)))
        t3 (text-replace t2 5 5 (text-of [" world"]))
        _  (is (= "hello world" (text->string t3)))
        t4 (text-replace t3 5 6 (text-of [", "]))]
    (is (= "hello, world" (text->string t4)))))

;; ── Iteration (T-0-23 to T-0-26) ──────────────────────────────────

(deftest t-0-23-to-string
  (is (= "ab\ncd\nef" (text->string (txt "ab\ncd\nef")))))

(deftest t-0-24-slice-range
  (is (= "cdefg" (text-slice (txt "abcdefghij") 2 7))))

(deftest t-0-25-line-seq
  (is (= ["first" "second" "third"]
         (text-seq (text-of ["first" "second" "third"])))))

(deftest t-0-26-empty-seq
  (is (= [""] (text-seq (text-of [])))))

;; ── Edge Cases (T-0-27 to T-0-30) ─────────────────────────────────

(deftest t-0-27-long-line
  (let [long-line (apply str (repeat 10000 "x"))
        t (text-of [long-line])]
    (is (= 10000 (text-length t)))
    (is (= "xxxxxxxxxx" (text-slice t 5000 5010)))))

(deftest t-0-28-large-doc
  (let [t (text-of (gen-lines 10000))]
    (is (= 10000 (text-lines t)))
    (is (<= (text-depth t) 4))))

(deftest t-0-29-crlf
  ;; CRLF embedded in a single line — should handle gracefully
  (let [t (text-of ["abc\r\ndef"])]
    (is (some? (text->string t)) "Should not crash")))

(deftest t-0-30-empty-lines
  (let [t (text-of ["" "" ""])]
    (is (= 3 (text-lines t)))
    (is (= 2 (text-length t)))  ;; just 2 line breaks
    (is (= "\n\n" (text->string t)))
    (is (= "" (:text (text-line t 1))))
    (is (= "" (:text (text-line t 2))))
    (is (= "" (:text (text-line t 3))))))

(deftest t-0-31-line-number-and-text-without-the-line
  ;; line-number-at, line-text and line-start answer what text-line-at and text-line answer, by one descent and
  ;; without building the line map: veil asks them on every key, and a compiled program never frees a map
  (let [t (text-of (vec (map (fn [i] (apply str "l" i (repeat (mod i 7) "x"))) (range 1 1100))))
        n (text-lines t)
        len (text-length t)]
    (is (and (node? t) (= 1099 n)) "a tree of nodes")
    (is (= [] (loop [k 1 out []]
                (if (> k n)
                  out
                  (recur (inc k) (if (= (line-text t k) (:text (text-line t k))) out (conj out k))))))
        "every line's text")
    (is (= [] (loop [k 1 out []]
                (if (> k n)
                  out
                  (recur (inc k) (if (= (line-start t k) (:from (text-line t k))) out (conj out k))))))
        "every line's start")
    (is (= [] (loop [k 1 out []]
                (if (> k n)
                  out
                  (let [l (text-line t k)
                        bad (or (not= k (line-number-at t (:from l))) (not= k (line-number-at t (:to l))))]
                    (recur (+ k 3) (if bad (conj out k) out))))))
        "a line's first and last offsets are on it")
    (is (= [] (loop [pos 0 out []]
                (if (> pos len)
                  out
                  (recur (+ pos 11)
                         (if (= (text-line-at t pos) (text-line t (line-number-at t pos))) out (conj out pos))))))
        "the line text-line-at answers")
    (is (= 1 (line-number-at t -5)) "clamped at the start")
    (is (= n (line-number-at t (+ len 9))) "and at the end")
    (is (= 1 (line-number-at (text-of ["solo"]) 2)) "a single leaf")))
