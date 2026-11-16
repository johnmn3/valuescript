;; bytewin_test.vs — U2.2 L-PORTPASS, F4: byte windows (bw_root + rt-text-ascii-base + rt-wfind in
;; vs/src/vs/kernel/wasm/program_runtime.vs, PLAN §L-PORTPASS done-when).
;; bw_root tracks the window intros a let's bindings make — base bound to (+ (rt-addr LEAF) 24), LEAF a
;; local — and fuses the byte scans over them: a one-binding loop stepping a cursor q from an init to a
;; bound B, testing the byte at base + q against a literal, becomes one rt-wfind port call. The fused
;; call and the unfused loop agree byte for byte: the first q in [init, B) whose byte is the literal,
;; else B. The scan's user-visible shape is F1's arm (a): the LineRange helper (macros.vs -f1-helper)
;; reads (mmap/u8 (+ base q)) with base = (long (+ (vs.core/rt-addr leaf) 24)), so the rows below ride
;; (vs.core/line-range-of s) seeds and reduce/map sites over them — the same surface fold_fusion_test
;; pins for arm (a), extended to F4's edges.
;; THE SITES SIT IN TOP-LEVEL DEFNS, not inside `is`: the passes walk compiled defns, so a site written
;; in an assertion would be left as written and test nothing.
;; PAIR-AGNOSTIC: bw_root has no env gate, so every assertion must pass on a pair WITHOUT the passes
;; (the pre-edit pair) and on the probe pair WITH them. A differing line, count, or order is the fusion
;; mis-firing. The OPERATOR-ONLY rows (D-F4-1's VS_F4=0 A/B, D-F4-5's small-leaf arm) are NOT asserted
;; here — their answers are not this lane's to settle; the pins that hold under every answer are.
(ns bytewin-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; ── arm (a) sites over a LineRange seed (the helper's scan is the fused loop) ─────────────────────────
(defn bw-lines [lr] (reduce conj [] (map identity lr)))
(defn bw-lens [lr] (reduce conj [] (map count lr)))
(defn bw-first-line [lr] (reduce (fn [a x] (if (nil? a) x a)) nil (map identity lr)))
(defn bw-longest [lr] (reduce (fn [a x] (max a (count x))) 0 (map identity lr)))
(defn bw-join [lr] (reduce str "" (map #(str % "|") lr)))

(def ascii-texts ["" "abc" "a\nb\nc" "a\nb\nc\n" "\n" "\n\n" "a\n\nb" "ab\ncd\n\nef"
                  "x\ry\nz" "a\r\nb\r\n" "trailing\r" "one long line with no newline at all"])

(deftest ascii-fixtures
  (doseq [s ascii-texts]
    (let [lr (vs.core/line-range-of s)
          v (str/split-lines s)]
      (testing (pr-str s)
        (is (= v (bw-lines lr)))
        (is (= (mapv count v) (bw-lens lr)))
        (is (= (first v) (bw-first-line lr)))
        (is (= (reduce max 0 (map count v)) (bw-longest lr)))
        (is (= (apply str (map #(str % "|") v)) (bw-join lr)))))))

;; ── multibyte fixtures: the scan counts BYTES, the lines are code points — both must agree ──────────
(def multi-texts ["é\nü\nz" "é;1.0\nü;2.0\r\nz;3.0\n" "日本語\n中文\n" "αβγ\nδεζ\n" "aé\nbé\ncé"])

(deftest multibyte-fixtures
  (doseq [s multi-texts]
    (let [lr (vs.core/line-range-of s)
          v (str/split-lines s)]
      (testing (pr-str s)
        (is (= v (bw-lines lr)) "multibyte lines survive the byte scan")
        (is (= (mapv count v) (bw-lens lr)) "line lengths are char counts, not byte counts")))))

;; ── the fused scan's edges, named by the done-when ───────────────────────────────────────────────────
(deftest scan-edges
  (testing "needle at the last byte of the window"
    (is (= ["ab"] (bw-lines (vs.core/line-range-of "ab\n"))))
    (is (= ["ab" "c"] (bw-lines (vs.core/line-range-of "ab\nc")))))
  (testing "needle past `we`: bytes beyond the bound are never the scan's answer"
    (is (= ["abc"] (bw-lines (vs.core/line-range-of "abc"))))
    (is (= ["abc"] (bw-lines (vs.core/line-range-of "abc\n")))))
  (testing "empty window / empty lines"
    (is (= [""] (bw-lines (vs.core/line-range-of ""))))
    (is (= [] (bw-lines (vs.core/line-range-of "\n\n"))))
    (is (= ["" "" "a"] (bw-lines (vs.core/line-range-of "\n\na")))))
  (testing "fewer than 8 windows: a whole text scanned line by line, short lines throughout"
    (doseq [s ["a\nb" "ab\nc" "a\nbb\nc\nd"]]
      (is (= (str/split-lines s) (bw-lines (vs.core/line-range-of s)))))))

;; ── WINDOW PHI sign shape: line text carrying "+5" / "-5" rides the window arithmetic untouched ────
(deftest window-phi-sign-shape
  (let [s "+5\n-5\n++5\n--5\n5+\n5-"
        lr (vs.core/line-range-of s)]
    (is (= ["+5" "-5" "++5" "--5" "5+" "5-"] (bw-lines lr)))
    (is (= [2 2 3 3 2 2] (bw-lens lr)))))

;; ── nil index throws NPE (the class), fused or not ───────────────────────────────────────────────────
(defn bw-nil-scan [lr] (reduce conj [] (map (fn [x] (nth x nil)) lr)))

(deftest nil-index-throws-npe
  (is (thrown? NullPointerException (bw-nil-scan (vs.core/line-range-of "ab\ncd")))))

;; ── ascii-base read-only pins (PLAN C-1.3 / C-7): the INDEX WORD discipline, observable rows only ───
;; rt-text-ascii-base is READ-ONLY by contract: one atomic load of the word @+20, never classify, never
;; CAS, never write. Its caller-visible consequences: repeated line reads over the same big leaf agree
;; with the split-lines ground truth every time (a word written wrongly, or a stale word trusted, would
;; eventually disagree), and a small leaf — whose word is never consulted (<= 10,216 bytes always scans)
;; answers exactly, however its block was recycled.
(defn big-ascii [n] (apply str (repeat n "abcdefgh\n")))          ;; 9-byte lines, all ASCII
(defn big-multi [n] (apply str (repeat n "éééé\n")))              ;; multibyte lines past the class bound

(deftest ascii-base-pins
  (let [s (big-ascii 2000)                                          ;; 18,000 bytes: past 10,216
        lr (vs.core/line-range-of s)]
    (is (= 2000 (count (bw-lines lr))))
    (is (= (bw-lines lr) (bw-lines (vs.core/line-range-of s))) "a second read of the same leaf agrees")
    (is (= (str/split-lines s) (bw-lines lr))))
  (let [s (big-multi 3000)                                          ;; 15,000 bytes of multibyte
        lr (vs.core/line-range-of s)]
    (is (= (str/split-lines s) (bw-lines lr)) "a big non-ASCII leaf answers by the walk, fused or not")
    (is (= [4 4 4] (take 3 (bw-lens lr)))))
  (testing "stale-word small block refused: small strings answer exactly, in bulk, after big ones"
    (let [big (big-ascii 2000)]
      (bw-lines (vs.core/line-range-of big))                        ;; churn the allocator with big leaves
      (doseq [s ["a\nb" "é\nü" "xy\nzw\n" ""]]
        (is (= (str/split-lines s) (bw-lines (vs.core/line-range-of s))))))))
