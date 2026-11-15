;; cst_compiled_test.vs — vs.cst on the compiled path (vs src Phase 0).
;;
;; vs.cst (vs/src/vs/cst.vs) runs compiled with no host interop. The expected values below are the BASE
;; (3c0c9d390) vs.cst's own answers, read off the unmodified source run on its JS host (ClojureScript, nbb)
;; — the oracle the work's formatter parity was proven against. Positions: the JS twin counted UTF-16 units;
;; here startByte / endByte are UTF-8 byte offsets (the native index of a string on the compiled path), so an
;; ASCII source's positions equal the oracle's and a non-ASCII source's are the oracle's converted to bytes;
;; line and col are the oracle's exactly.
(ns cst-compiled-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cst :as cst]))

;; A fixture under vs/test/src-editing, from the repository root (the suite's working directory) or from vs/.
(defn fixture [rel]
  (try (slurp (str "vs/test/src-editing/" rel))
       (catch Exception e (slurp (str "test/src-editing/" rel)))))

;; Pre-order rows [depth type raw startByte endByte line col] — the oracle dump's shape (no loc: -1).
(defn dump [n depth acc]
  (let [loc (aget n cst/N-LOC)
        row [depth (cst/cst-type n) (let [r (cst/cst-raw n)] (if (nil? r) "" r))
             (if (nil? loc) -1 (aget loc cst/L-START)) (if (nil? loc) -1 (aget loc cst/L-END))
             (if (nil? loc) -1 (aget loc cst/L-LINE)) (if (nil? loc) -1 (aget loc cst/L-COL))]
        acc (conj acc row)
        n-ch (cst/cst-child-count n)]
    (loop [i 0 acc acc]
      (if (< i n-ch) (recur (inc i) (dump (cst/cst-child-at n i) (inc depth) acc)) acc))))
(def ascii-src "(ns demo.core\n  (:require [clojure.string :as str]))\n;; c\n(defn f [x] (+ x 1)) ; t\n#{1 2} #(inc %) @a 'q `(~x ~@y) #_skip #\"re\" #'v ^:k m ^{:a 1} n #:ns{:a 1} #::{:b 2}\n(def s \"a\\nb\") \\a \\space \\newline ##Inf ##-Inf 1e5 0x1F :k ::kk nil true false\n#?(:clj 1 :cljs 2) #tag val # x\n)(]\n[1 2")
(def uni-src "(def s \"é—😀\") ;; café — 😀\n(f é 😀x \\é)\n")

;; the oracle's dump of ascii-src
(def ascii-dump
  [[0 "root" "(ns demo.core\n  (:require [clojure.string :as str]))\n;; c\n(defn f [x] (+ x 1)) ; t\n#{1 2} #(inc %) @a 'q `(~x ~@y) #_skip #\"re\" #'v ^:k m ^{:a 1} n #:ns{:a 1} #::{:b 2}\n(def s \"a\\nb\") \\a \\space \\newline ##Inf ##-Inf 1e5 0x1F :k ::kk nil true false\n#?(:clj 1 :cljs 2) #tag val # x\n)(]\n[1 2" 0 288 1 1]
   [1 "list" "" 0 52 1 1]
   [2 "symbol" "ns" 1 3 1 2]
   [2 "ws" " " 3 4 1 5]
   [2 "symbol" "demo.core" 4 13 1 5]
   [2 "ws" "\n  " 13 16 2 3]
   [2 "list" "" 16 51 2 3]
   [3 "keyword" ":require" 17 25 2 12]
   [3 "ws" " " 25 26 2 13]
   [3 "vector" "" 26 50 2 13]
   [4 "symbol" "clojure.string" 27 41 2 14]
   [4 "ws" " " 41 42 2 29]
   [4 "keyword" ":as" 42 45 2 32]
   [4 "ws" " " 45 46 2 33]
   [4 "symbol" "str" 46 49 2 33]
   [1 "ws" "\n" 52 53 3 1]
   [1 "comment" ";; c" 53 57 3 5]
   [1 "ws" "\n" 57 58 4 1]
   [1 "list" "" 58 78 4 1]
   [2 "symbol" "defn" 59 63 4 2]
   [2 "ws" " " 63 64 4 7]
   [2 "symbol" "f" 64 65 4 7]
   [2 "ws" " " 65 66 4 9]
   [2 "vector" "" 66 69 4 9]
   [3 "symbol" "x" 67 68 4 10]
   [2 "ws" " " 69 70 4 13]
   [2 "list" "" 70 77 4 13]
   [3 "symbol" "+" 71 72 4 14]
   [3 "ws" " " 72 73 4 16]
   [3 "symbol" "x" 73 74 4 16]
   [3 "ws" " " 74 75 4 18]
   [3 "number" "1" 75 76 4 18]
   [1 "ws" " " 78 79 4 22]
   [1 "comment" "; t" 79 82 4 25]
   [1 "ws" "\n" 82 83 5 1]
   [1 "set" "" 84 89 5 2]
   [2 "number" "1" 85 86 5 3]
   [2 "ws" " " 86 87 5 5]
   [2 "number" "2" 87 88 5 5]
   [1 "ws" " " 89 90 5 8]
   [1 "anon-fn" "" 90 98 5 8]
   [2 "symbol" "inc" 92 95 5 10]
   [2 "ws" " " 95 96 5 14]
   [2 "symbol" "%" 96 97 5 14]
   [1 "ws" " " 98 99 5 17]
   [1 "deref" "" 99 101 5 17]
   [2 "symbol" "a" 100 101 5 18]
   [1 "ws" " " 101 102 5 20]
   [1 "quote" "" 102 104 5 20]
   [2 "symbol" "q" 103 104 5 21]
   [1 "ws" " " 104 105 5 23]
   [1 "syntax-quote" "" 105 114 5 23]
   [2 "list" "" 106 114 5 24]
   [3 "unquote" "" 107 109 5 25]
   [4 "symbol" "x" 108 109 5 26]
   [3 "ws" " " 109 110 5 28]
   [3 "unquote-splicing" "" 110 113 5 28]
   [4 "symbol" "y" 112 113 5 30]
   [1 "ws" " " 114 115 5 33]
   [1 "discard" "" 115 121 5 33]
   [2 "symbol" "skip" 117 121 5 35]
   [1 "ws" " " 121 122 5 40]
   [1 "regex" "#\"re\"" 122 127 5 45]
   [1 "ws" " " 127 128 5 46]
   [1 "var-quote" "" 128 131 5 46]
   [2 "symbol" "v" 130 131 5 48]
   [1 "ws" " " 131 132 5 50]
   [1 "meta" "" 132 137 5 50]
   [2 "keyword" ":k" 133 135 5 53]
   [2 "ws" " " 135 136 5 54]
   [2 "symbol" "m" 136 137 5 54]
   [1 "ws" " " 137 138 5 56]
   [1 "meta" "" 138 147 5 56]
   [2 "map" "" 139 145 5 57]
   [3 "keyword" ":a" 140 142 5 60]
   [3 "ws" " " 142 143 5 61]
   [3 "number" "1" 143 144 5 61]
   [2 "ws" " " 145 146 5 64]
   [2 "symbol" "n" 146 147 5 64]
   [1 "ws" " " 147 148 5 66]
   [1 "ns-map" "" 148 158 5 76]
   [2 "keyword" ":a" 153 155 5 73]
   [2 "ws" " " 155 156 5 74]
   [2 "number" "1" 156 157 5 74]
   [1 "ws" " " 158 159 5 77]
   [1 "ns-map" "" 159 168 5 86]
   [2 "keyword" ":b" 163 165 5 83]
   [2 "ws" " " 165 166 5 84]
   [2 "number" "2" 166 167 5 84]
   [1 "ws" "\n" 168 169 6 1]
   [1 "list" "" 169 183 6 1]
   [2 "symbol" "def" 170 173 6 2]
   [2 "ws" " " 173 174 6 6]
   [2 "symbol" "s" 174 175 6 6]
   [2 "ws" " " 175 176 6 8]
   [2 "string" "\"a\\nb\"" 176 182 6 14]
   [1 "ws" " " 183 184 6 16]
   [1 "char" "\\a" 184 186 6 18]
   [1 "ws" " " 186 187 6 19]
   [1 "char" "\\space" 187 193 6 25]
   [1 "ws" " " 193 194 6 26]
   [1 "char" "\\newline" 194 202 6 34]
   [1 "ws" " " 202 203 6 35]
   [1 "symbol" "##Inf" 203 208 6 40]
   [1 "ws" " " 208 209 6 41]
   [1 "symbol" "##-Inf" 209 215 6 47]
   [1 "ws" " " 215 216 6 48]
   [1 "number" "1e5" 216 219 6 48]
   [1 "ws" " " 219 220 6 52]
   [1 "number" "0x1F" 220 224 6 52]
   [1 "ws" " " 224 225 6 57]
   [1 "keyword" ":k" 225 227 6 59]
   [1 "ws" " " 227 228 6 60]
   [1 "keyword" "::kk" 228 232 6 64]
   [1 "ws" " " 232 233 6 65]
   [1 "nil" "nil" 233 236 6 65]
   [1 "ws" " " 236 237 6 69]
   [1 "boolean" "true" 237 241 6 69]
   [1 "ws" " " 241 242 6 74]
   [1 "boolean" "false" 242 247 6 74]
   [1 "ws" "\n" 247 248 7 1]
   [1 "tagged" "" 248 266 7 1]
   [2 "symbol" "?" 249 250 7 2]
   [2 "list" "" 250 266 7 3]
   [3 "keyword" ":clj" 251 255 7 8]
   [3 "ws" " " 255 256 7 9]
   [3 "number" "1" 256 257 7 9]
   [3 "ws" " " 257 258 7 11]
   [3 "keyword" ":cljs" 258 263 7 16]
   [3 "ws" " " 263 264 7 17]
   [3 "number" "2" 264 265 7 17]
   [1 "ws" " " 266 267 7 20]
   [1 "tagged" "" 267 275 7 20]
   [2 "symbol" "tag" 268 271 7 21]
   [2 "ws" " " 271 272 7 25]
   [2 "symbol" "val" 272 275 7 25]
   [1 "ws" " " 275 276 7 29]
   [1 "tagged" "" 276 279 7 29]
   [2 "symbol" "" 277 277 7 30]
   [2 "ws" " " 277 278 7 31]
   [2 "symbol" "x" 278 279 7 31]
   [1 "ws" "\n" 279 280 8 1]
   [1 "symbol" ")" 280 281 8 2]
   [1 "list" "" 281 288 8 2]
   [2 "symbol" "]" 282 283 8 4]
   [2 "ws" "\n" 283 284 9 1]
   [2 "vector" "" 284 288 9 1]
   [3 "number" "1" 285 286 9 2]
   [3 "ws" " " 286 287 9 4]
   [3 "number" "2" 287 288 9 4]])

;; the oracle's dump of uni-src, its UTF-16 offsets converted to UTF-8 byte offsets
(def uni-dump
  [[0 "root" "(def s \"é—😀\") ;; café — 😀\n(f é 😀x \\é)\n" 0 55 1 1]
   [1 "list" "" 0 19 1 1]
   [2 "symbol" "def" 1 4 1 2]
   [2 "ws" " " 4 5 1 6]
   [2 "symbol" "s" 5 6 1 6]
   [2 "ws" " " 6 7 1 8]
   [2 "string" "\"é—😀\"" 7 18 1 14]
   [1 "ws" " " 19 20 1 16]
   [1 "comment" ";; café — 😀" 20 37 1 28]
   [1 "ws" "\n" 37 38 2 1]
   [1 "list" "" 38 54 2 1]
   [2 "symbol" "f" 39 40 2 2]
   [2 "ws" " " 40 41 2 4]
   [2 "symbol" "é" 41 43 2 4]
   [2 "ws" " " 43 44 2 6]
   [2 "symbol" "😀x" 44 49 2 6]
   [2 "ws" " " 49 50 2 10]
   [2 "char" "\\é" 50 53 2 12]
   [1 "ws" "\n" 54 55 3 1]])

(deftest round-trip-is-lossless
  (testing "inline sources: every production, unbalanced and stray input, CR, trivia only, empty"
    (doseq [src [ascii-src uni-src "" "   " "(((" ")))" "(a)\r\n(b)\r\n" "# x" "#" "\\" "\"open"
                 "#?(:clj 1 :cljs 2) #?@(:clj [1]) #:a{:b 1} #::{:c 2}" "{:a 1, :b 2}" "^{:m 1} ^:k x"]]
      (is (= src (cst/cst-to-string (cst/parse src))) (pr-str src))))
  (testing "the src-editing fixtures"
    (doseq [f ["app.vs" "helpers.vs" "weird.vs" "coal-mine/problem_164.cljc" "coal-mine/problem_16.cljc"
               "coal-mine/problem_3.cljc"]]
      (let [src (fixture f)]
        (is (= src (cst/cst-to-string (cst/parse src))) f)))))

(deftest node-positions-match-the-oracle
  (testing "an ASCII source: every node's type, raw, byte span, line and col"
    (let [d (dump (cst/parse ascii-src) 0 [])]
      (is (= (count ascii-dump) (count d)))
      (doseq [i (range (min (count d) (count ascii-dump)))]
        (is (= (nth ascii-dump i) (nth d i)) (str "row " i)))))
  (testing "a non-ASCII source: byte spans, and line/col as the JS twin counted them (an astral char is 2 cols)"
    (let [d (dump (cst/parse uni-src) 0 [])]
      (is (= (count uni-dump) (count d)))
      (doseq [i (range (min (count d) (count uni-dump)))]
        (is (= (nth uni-dump i) (nth d i)) (str "row " i))))))

;; [token type value-as-the-oracle-printed-it] — a number's value compared with ==
(def token-facts
  [["0" "number" "0"]
   ["42" "number" "42"]
   ["-7" "number" "-7"]
   ["+3" "number" "3"]
   ["1.5" "number" "1.5"]
   ["1." "number" "1"]
   [".5" "number" "0.5"]
   ["+.5" "number" "0.5"]
   ["-.5" "number" "-0.5"]
   ["1e5" "number" "100000"]
   ["1E5" "number" "100000"]
   ["1e+5" "number" "100000"]
   ["1e-5" "number" "0.00001"]
   ["1e" "symbol" "1e"]
   ["1e+" "symbol" "1e+"]
   ["0x1F" "number" "31"]
   ["0X1f" "number" "31"]
   ["0x" "symbol" "0x"]
   ["0xG" "symbol" "0xG"]
   ["0o17" "number" "15"]
   ["0b101" "number" "5"]
   ["0b" "symbol" "0b"]
   ["-0x10" "symbol" "-0x10"]
   ["+0x10" "symbol" "+0x10"]
   ["08" "number" "8"]
   ["00" "number" "0"]
   ["1N" "symbol" "1N"]
   ["1M" "symbol" "1M"]
   ["2r101" "symbol" "2r101"]
   ["1/2" "symbol" "1/2"]
   ["1_000" "symbol" "1_000"]
   ["123abc" "symbol" "123abc"]
   ["1e999" "number" "Infinity"]
   ["-1e999" "number" "-Infinity"]
   ["0x1FFFFFFFFFFFFF" "number" "9007199254740991"]
   ["0x20000000000001" "number" "9007199254740992"]
   ["0x20000000000003" "number" "9007199254740996"]
   ["0x1fffffffffffff8" "number" "144115188075855870"]
   ["9007199254740993" "number" "9007199254740992"]
   ["0.1" "number" "0.1"]
   ["1e-400" "number" "0"]
   ["5e-324" "number" "5e-324"]
   ["1.7976931348623157e308" "number" "1.7976931348623157e+308"]
   ["4.9e-324" "number" "5e-324"]
   ["1e23" "number" "1e+23"]
   ["0x" "symbol" "0x"]
   ["0.000001" "number" "0.000001"]])

;; the numbers' values as literals (the reader's correctly rounded conversion reads each to the same double)
(def token-numbers
  {"0" 0
   "42" 42
   "-7" -7
   "+3" 3
   "1.5" 1.5
   "1." 1
   ".5" 0.5
   "+.5" 0.5
   "-.5" -0.5
   "1e5" 100000
   "1E5" 100000
   "1e+5" 100000
   "1e-5" 0.00001
   "0x1F" 31
   "0X1f" 31
   "0o17" 15
   "0b101" 5
   "08" 8
   "00" 0
   "1e999" ##Inf
   "-1e999" ##-Inf
   "0x1FFFFFFFFFFFFF" 9007199254740991
   "0x20000000000001" 9007199254740992
   "0x20000000000003" 9007199254740996
   ;; the oracle's double (JS prints it 144115188075855870); spelled as a Double since UP1 A2, where an integer
   ;; literal is an exact Long — 144115188075855870 is not this value (the A5+A2+source-map collation)
   "0x1fffffffffffff8" 1.4411518807585587E17
   "9007199254740993" 9007199254740992
   "0.1" 0.1
   "1e-400" 0
   "5e-324" 5e-324
   "1.7976931348623157e308" 1.7976931348623157e+308
   "4.9e-324" 5e-324
   "1e23" 1e+23
   "0.000001" 0.000001})

(deftest tokens-classify-as-js-numbers-or-symbols
  (doseq [[t ty v] token-facts]
    (let [n (cst/form-at (cst/parse t) 0)]
      (is (= ty (cst/cst-type n)) t)
      (if (= ty "number")
        (is (== (get token-numbers t) (cst/cst-value n)) t)
        (is (= v (cst/cst-value n)) t)))))

;; [token type value] for string tokens: the JSON decode, or the text between the quotes
(def string-facts
  [["\"a\\nb\"" "string" "a\nb"]
   ["\"\\u00e9x\"" "string" "éx"]
   ["\"\\uD83D\\uDE00\"" "string" "😀"]
   ["\"q\\\"q\"" "string" "q\"q"]
   ["\"bad \\q escape\"" "string" "bad \\q escape"]
   ["\"multi\nline\"" "string" "multi\nline"]
   ["\"tab\\tslash\\/\"" "string" "tab\tslash/"]
   ["\"\\b\\f\\r\"" "string" "\u0008\u000c\r"]
   ["\"plain é\"" "string" "plain é"]
   ["\"unterminated" "string" "unterminate"]])

(deftest string-tokens-decode-as-json-parse
  (doseq [[t ty v] string-facts]
    (let [n (cst/form-at (cst/parse t) 0)]
      (is (= ty (cst/cst-type n)) t)
      (is (= v (cst/cst-value n)) t)))
  (testing "a lone surrogate escape is the char itself (the runtime's 3-byte encoding, as the reader reads \\uD83D)"
    (is (= (str (char 55357)) (cst/cst-value (cst/form-at (cst/parse "\"\\uD83D\"") 0))))))

(deftest leaf-values
  (let [vals (fn [src] (mapv (fn [i] (let [n (cst/form-at (cst/parse src) i)] [(cst/cst-type n) (cst/cst-value n)]))
                             (range (cst/form-count (cst/parse src)))))]
    (is (= [["nil" nil] ["boolean" true] ["boolean" false] ["keyword" ":k"] ["keyword" "::kk"] ["char" "\\a"]
            ["regex" "a\\\"b"] ["symbol" "##Inf"] ["symbol" "x"]]
           (vals "nil true false :k ::kk \\a #\"a\\\"b\" ##Inf x")))
    (testing "trivia carries no value; the nil token's value is present and nil (metal keeps the difference)"
      (let [root (cst/parse "nil ;; c")
            m (cst/convert-node root)]
        (is (contains? (nth (:children m) 0) :value))
        (is (nil? (:value (nth (:children m) 0))))
        (is (not (contains? (nth (:children m) 1) :value)))
        (is (not (contains? (nth (:children m) 2) :value)))))))

(def fixture-defs
  {"app.vs" [["config" "create-user" "validate-user" "process-users" "summarize" "secret-key" "multi-arity" "with-conditions" "data" "deeply-nested"] [["config" "def"] ["create-user" "defn"] ["validate-user" "defn"] ["process-users" "defn"] ["summarize" "defn"] ["secret-key" "def"] ["multi-arity" "defn"] ["with-conditions" "defn"] ["data" "def"] ["deeply-nested" "defn"]]]
   "helpers.vs" [["format-user" "create-admin" "validate-and-create" "summarize-team"] [["format-user" "defn"] ["create-admin" "defn"] ["validate-and-create" "defn"] ["summarize-team" "defn"]]]
   "weird.vs" [["pattern" "newline-char" "space-char" "pipeline" "destructure-all" "*binding-var*" "hidden-thing" "inc-all" "doubled" "add-pair" "long-string" "my-set" "empty-things" "format-date" "create-error"] [["pattern" "def"] ["newline-char" "def"] ["space-char" "def"] ["pipeline" "defn"] ["destructure-all" "defn"] ["*binding-var*" "def"] ["hidden-thing" "def"] ["inc-all" "def"] ["doubled" "def"] ["add-pair" "def"] ["long-string" "def"] ["my-set" "def"] ["empty-things" "def"] ["format-date" "defn"] ["create-error" "defn"]]]})

(deftest def-finding
  (doseq [[f [names kinds]] fixture-defs]
    (let [root (cst/parse (fixture f))]
      (is (= names (vec (cst/list-defs root))) f)
      (is (= kinds (mapv (fn [r] [(get r "name") (get r "kind")]) (cst/list-defs-with-kind root))) f)
      (doseq [nm names]
        (let [d (cst/find-def root nm)]
          (is (not (nil? d)) nm)
          (is (= "list" (cst/cst-type d)) nm)))))
  (testing "metadata on the name, a heuristic head, a miss"
    (let [root (cst/parse "(defn ^:private a [] 1) (defT b) (def-thing c) (deflater d) (foo e)")]
      (is (= ["a" "b" "c"] (vec (cst/list-defs root))))
      (is (= "(defn ^:private a [] 1)" (cst/cst-to-string (cst/find-def root "a"))))
      (is (nil? (cst/find-def root "d"))))))

(deftest navigation
  (let [root (cst/parse "{:a 1 :b [10 20 {:c \"x\"}]} (f) ^:m (g)")
        m (cst/form-at root 0)]
    (is (= 3 (cst/form-count root)))
    (is (= "1" (cst/cst-raw (cst/map-get m ":a"))))
    (is (= "20" (cst/cst-raw (cst/cst-get-in root [0 ":b" 1]))))
    (is (= "\"x\"" (cst/cst-raw (cst/cst-get-in root [0 ":b" 2 ":c"]))))
    (is (nil? (cst/cst-get-in root [0 ":zz"])))
    (is (= "{:a 1 :b [10 20 {:c \"x\"}]}" (cst/sexpr m)))
    (is (= "(g)" (cst/cst-to-string (cst/unwrap-meta (cst/form-at root 2)))))
    (is (= 2 (cst/child-index-of root (cst/form-at root 1))))
    (is (= -1 (cst/child-index-of root (cst/parse "(f)"))))))

(deftest wood-editing-is-in-place
  (let [root (cst/parse "(a b c)")
        lst (cst/form-at root 0)
        kids (cst/cst-children lst)
        x (cst/form-at (cst/parse "x") 0)
        y (cst/form-at (cst/parse "y") 0)]
    (is (identical? lst (cst/cst-replace-child lst 0 x)))
    (is (= "(x b c)" (cst/cst-to-string lst)))
    (is (identical? kids (cst/cst-children lst)) "the same children array, edited in place")
    (cst/cst-splice-children lst 1 3 [y])
    (is (= "(xyc)" (cst/cst-to-string lst)))
    (cst/cst-append-children lst [(cst/mk-ws " " lst) x])
    (is (= "(xyc x)" (cst/cst-to-string lst)))
    (testing "a write one past the end pads as a JS array's holes do"
      (let [l2 (cst/form-at (cst/parse "(p)") 0)]
        (cst/cst-replace-child l2 2 x)
        (is (= 3 (cst/cst-child-count l2)))
        (is (nil? (cst/cst-child-at l2 1)))))
    (testing "cst-with-children copies the node, never its memo cell"
      (cst/cst-set-memo-cell! lst [1 2])
      (let [c (cst/cst-with-children lst [x])]
        (is (not (identical? c lst)))
        (is (= "(x)" (cst/cst-to-string c)))
        (is (= "(xyc x)" (cst/cst-to-string lst)))
        (is (nil? (cst/cst-memo-cell c)))
        (is (= [1 2] (cst/cst-memo-cell lst)))))
    (testing "cst-transform: structural sharing when nothing changes, a copy when something does"
      (let [r (cst/parse "(a (b c) d)")]
        (is (identical? r (cst/cst-transform r (fn [n] n))))
        (let [t (cst/cst-transform r (fn [n] (if (= "c" (cst/cst-raw n)) x n)))]
          (is (= "(a (b x) d)" (cst/cst-to-string t)))
          (is (= "(a (b c) d)" (cst/cst-to-string r))))))))

(deftest metal-conversion-and-editing
  (let [root (cst/parse "(defn f [x] ;; c\n  (+ x 1))")
        m (cst/convert-node root)
        lst (nth (:children m) 0)]
    (is (= "root" (:type m)))
    (is (= [1 1 0 27] (:loc m)))
    (is (= "(" (:open lst)))
    (is (= ")" (:close lst)))
    (is (= "(defn f [x] ;; c\n  (+ x 1))" (cst/cst-to-string m)))
    (is (= ["f"] (vec (cst/list-defs m))))
    (let [m2 (cst/cst-replace-child lst 0 (cst/mk-ws "" lst))]
      (is (not (identical? m2 lst)))
      (is (= "(defn f [x] ;; c\n  (+ x 1))" (cst/cst-to-string lst)))
      (is (= "( f [x] ;; c\n  (+ x 1))" (cst/cst-to-string m2))))))

(deftest builder-protocol
  (testing "a builder that is not the wood builder is called through its fns"
    (let [counts (make-array 2)
          b {"wantsLoc" false
             "leaf" (fn [tag start end loc] (aset counts 0 (inc (or (aget counts 0) 0))) [tag start end])
             "branch" (fn [tag start end kids open close loc] (aset counts 1 (inc (or (aget counts 1) 0)))
                        [tag start end (count kids) open close])}
          cur (cst/make-cursor "(a [b] c) d" b)
          nodes (cst/read-all cur)]
      (is (= 7 (aget counts 0)) "a b c d, and the three ws runs")
      (is (= 2 (aget counts 1)) "the list and the vector")
      (is (= [cst/T-LIST 0 9 5 "(" ")"] (aget nodes 0)))))
  (testing "parse-incremental: a trivia run, then at most one form, then an empty batch"
    (let [cur (cst/parse-incremental-start " (a) ;; c\n(b)")
          sizes (loop [acc []] (let [b (cst/parse-incremental-next cur)] (if (= 0 (alength b)) acc (recur (conj acc (alength b))))))]
      (is (= [2 4] sizes)))))

(deftest astral-characters
  (testing "a char literal past the BMP reads as one char (the JS twin read half of its surrogate pair)"
    (let [root (cst/parse "[\\😀 x]")
          v (cst/form-at root 0)]
      (is (= 2 (cst/form-count v)))
      (is (= "\\😀" (cst/cst-raw (cst/form-at v 0)))))))
