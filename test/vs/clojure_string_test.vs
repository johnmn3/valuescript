(ns clojure-string-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.edn :as edn]
            [clojure.string :as str]))

;; Pins clojure.string on the compiled path: the linked program resolves the
;; namespace's functions from the core, and this file's own
;; (:require [clojure.string :as str]) resolving at all is the first
;; assertion. (It began as the pin for a Node-era clojure.string server in the
;; retired JS host, core_surface.vs; the wasm leg serves the same names.)

(deftest string-predicates
  (testing "membership and edges"
    (is (= true (str/includes? "abcdef" "cd")))
    (is (= false (str/includes? "abcdef" "zz")))
    (is (= true (str/starts-with? "abcdef" "abc")))
    (is (= false (str/starts-with? "abcdef" "bcd")))
    (is (= true (str/ends-with? "abcdef" "def")))
    (is (= false (str/ends-with? "abcdef" "cde"))))
  (testing "blank?"
    (is (= true (str/blank? "")))
    (is (= true (str/blank? "   ")))
    (is (= false (str/blank? "a")))))

(deftest string-case-and-trim
  (testing "case"
    (is (= "ABC" (str/upper-case "abc")))
    (is (= "abc" (str/lower-case "ABC")))
    (is (= "ABC" (str/upper-case "ABC"))))
  (testing "trim"
    (is (= "a" (str/trim "   a   ")))
    (is (= "a b" (str/trim "  a b  ")))
    (is (= "" (str/trim "   ")))))

(deftest string-index-of
  (testing "index-of answers the FIRST match, last-index-of the LAST"
    (is (= 1 (str/index-of "abcabc" "b")))
    (is (= 4 (str/last-index-of "abcabc" "b")))
    (is (= 0 (str/index-of "abcabc" "a")))
    (is (= 3 (str/last-index-of "abcabc" "a"))))
  (testing "a miss is nil, never -1"
    (is (= nil (str/index-of "abc" "z")))
    (is (= nil (str/last-index-of "abc" "z")))))

(deftest string-replace-is-all-occurrences
  ;; THE assertion this server exists for. Clojure's contract is
  ;; all-occurrences; JS .replace with a string match replaces only the
  ;; FIRST. vs.wasm.types munge-name/unmunge-name reduce over munge-pairs
  ;; calling (str/replace acc from to) per pair, so a first-only replace
  ;; munges `foo-bar-baz` to `foo_bar-baz` and every round-trip assertion
  ;; in the wasm suites reads a half-munged name.
  (testing "every occurrence of a string match is replaced"
    (is (= "foo_bar_baz" (str/replace "foo-bar-baz" "-" "_")))
    (is (= "bbb" (str/replace "aaa" "a" "b")))
    (is (= "x" (str/replace "x" "-" "_")))
    (is (= "_a_b_" (str/replace "-a-b-" "-" "_"))))
  (testing "the munge shape vs.wasm.types actually uses round-trips"
    (is (= "a_b_c" (str/replace "a-b-c" "-" "_")))
    (is (= "a-b-c" (str/replace (str/replace "a-b-c" "-" "_") "_" "-")))
    (is (= "_EQ_x_EQ_" (str/replace "=x=" "=" "_EQ_")))))

(deftest string-join-and-split
  (testing "join"
    (is (= "a,b,c" (str/join "," ["a" "b" "c"])))
    (is (= "abc" (str/join "" ["a" "b" "c"])))
    (is (= "a" (str/join "," ["a"])))
    (is (= "" (str/join "," []))))
  (testing "split answers each field"
    (is (= 3 (count (str/split "a,b,c" ","))))
    (is (= "a" (nth (str/split "a,b,c" ",") 0)))
    (is (= "c" (nth (str/split "a,b,c" ",") 2))))
  (testing "split-lines drops the separator and a trailing \\r"
    (is (= 2 (count (str/split-lines "a\nb"))))
    (is (= "a" (nth (str/split-lines "a\nb") 0)))
    (is (= "b" (nth (str/split-lines "a\r\nb") 1)))
    (is (= "a" (nth (str/split-lines "a\r\nb") 0)))))

;; ── W9 D1 (Landing D): lf_find's ctz — a needle at every offset across a word boundary ──────────────────
;; lf_find (program_runtime.vs) finds a one-byte needle's index from the lowest set bit of its SWAR flag
;; word; D1 replaced the multiply fold with one ctz. These rows pin the bit-to-byte index at every offset
;; 0..17 (two words and the seam), present and absent, over window lengths 0..20 — through cs_find, the
;; caller str/index-of reaches lf_find by.
(deftest lf-find-offset-fuzz
  (doseq [len (range 0 21) off (range 0 18)]
    (let [base (apply str (repeat len "a"))
          s (if (< off len) (str (subs base 0 off) "b" (subs base (inc off))) base)]
      (is (= (if (< off len) off -1) (or (str/index-of s "b") -1)) (str "needle len " len " off " off))))
  (doseq [len (range 0 21)]
    (is (= -1 (or (str/index-of (apply str (repeat len "a")) "b") -1)) (str "absent len " len)))
  (testing "multi-byte needles still take the candidate path"
    (is (= 3 (str/index-of "aaaXYaaa" "XY")))
    (is (= -1 (or (str/index-of "aaaXYaaa" "XZ") -1)))
    (is (= ["a" "b" "c"] (str/split "a,b,c" ",")))))

;; a char past U+FFFF, two chars to Clojure and four bytes here, is walked over whole. Every answer is Clojure
;; 1.12.0's, measured 2026-12-26; before, the rows marked x threw "not a character" and the ones marked b answered
;; broken bytes (core.vs prog-h-cs-char-at)
(deftest a-char-past-u-ffff
  (testing "trim and case"
    (is (= "a \ud83d\ude00" (str/trim "a \ud83d\ude00 ")))                ; x
    (is (= "\ud83d\ude00" (str/trim "\n\ud83d\ude00")))                   ; x
    (is (= " \ud83d\ude00" (str/trimr " \ud83d\ude00 ")))                 ; x
    (is (= "\ud83d\ude00 " (str/triml " \ud83d\ude00 ")))
    (is (= false (str/blank? " \ud83d\ude00")))
    (is (= "\u00c9A\u6f22\ud83d\ude00BSS" (str/upper-case "\u00e9a\u6f22\ud83d\ude00b\u00df")))  ; x
    (is (= "A\ud83d\ude00" (str/upper-case "a\ud83d\ude00")))              ; x: the walk ends on it
    (is (= "a\ud83d\ude00b" (str/lower-case "A\ud83d\ude00B")))            ; x
    (is (= "\ud83d\ude00ab" (str/capitalize "\ud83d\ude00aB"))))           ; x
  (testing "a person, a skin tone, a joiner and a thing: every char kept"
    (is (= "\ud83d\udc69\ud83c\udffd\u200d\ud83d\udcbb" (str/trim " \ud83d\udc69\ud83c\udffd\u200d\ud83d\udcbb\t"))))  ; x
  (testing "reverse and escape"
    (is (= "b\ud83d\ude00a" (str/reverse "a\ud83d\ude00b")))               ; b
    (is (= "\ud83d\ude00a" (str/reverse "a\ud83d\ude00")))                 ; b: the walk ends on it
    (is (= "a\ud83d\ude00B" (str/escape "a\ud83d\ude00b" {\b "B"})))        ; b
    (is (= "u233;u55357;u56832;b"                                          ; b: escape asks for each half
           (str/escape "\u00e9\ud83d\ude00b" (fn [c] (when (> (int c) 126) (str "u" (int c) ";")))))))
  (testing "clojure.edn"
    (is (= "a\ud83d\ude00b" (edn/read-string "\"a\ud83d\ude00b\"")))         ; x
    (is (= {:a "\ud83d\ude00" :b [1 "\u6f22"]} (edn/read-string "{:a \"\ud83d\ude00\" :b [1 \"\u6f22\"]}")))  ; x
    (is (= (keyword "\ud83d\ude00") (edn/read-string ":\ud83d\ude00")))))  ; x
