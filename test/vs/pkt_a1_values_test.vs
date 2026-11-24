(ns pkt-a1-values-test
  "UP1 A1 — keywords, chars and strings are distinct value types with Clojure's semantics (the ruling of
   2026-10-04). Slice 1, keywords: a keyword is a value class of its own (program-runtime.wat 'kwlf'), never equal
   to the string of its text and never a string?; it prints as itself while a ':'-led string prints quoted; map keys,
   set members, hashing, compare, read-string and the keyword fns keep the two apart. Before slice 1, every assertion
   that tells :a from \":a\" was false: a keyword was the string \":a\". Slice 2, chars: a char is a value class of
   its own (program-runtime.wat 'chlf'), never a one-character string; a string's elements are chars; a char prints
   as the reader reads it, keys and hashes apart from the string of its text, and compares by its code point. Slice 3,
   strings: a user namespace's string counts, slices and indexes in chars (code points), not UTF-8 bytes, while the
   host methods stay the byte view and take a char argument as its text. Slice 4,
   the keyword fns: find-keyword and Keyword/find mint nothing, keyword-identical?, keyword's argument contract, :keys
   of keywords; and the reader's octal string escapes (\\NNN, one char)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as cs]))

(deftest a-keyword-is-not-a-string
  (testing "equality and the predicates"
    (is (not (= :a ":a")))
    (is (not (= ":a" :a)))
    (is (= :a :a))
    (is (= :a/b :a/b))
    (is (not (= :a :b)))
    (is (keyword? :a))
    (is (not (keyword? ":a")))
    (is (string? ":a"))
    (is (not (string? :a)))
    (is (ident? :a))
    (is (not (ident? ":a")))
    (is (simple-keyword? :a))
    (is (qualified-keyword? :a/b))
    (is (not (qualified-keyword? ":a/b"))))
  (testing "the keyword fns"
    (is (= :a (keyword "a")))
    (is (= :a/b (keyword "a" "b")))
    (is (= :a/b (keyword "a/b")))
    (is (= :a (keyword 'a)))
    (is (= :x (keyword :x)))
    (is (keyword? (keyword "a")))
    (is (= "a" (name :a)))
    (is (= "b" (name :a/b)))
    (is (= "a" (namespace :a/b)))
    (is (nil? (namespace :a)))
    (is (= ":a" (name ":a")))
    (is (= 'a/b (symbol :a/b)))
    (is (= ":a" (str :a)))
    (is (= ":a/b" (str :a/b)))
    (is (= "x:a" (str "x" :a)))
    (is (thrown? Exception (count :a)))))

(deftest a-keyword-prints-as-itself-a-string-quoted
  (is (= ":a" (pr-str :a)))
  (is (= "\":a\"" (pr-str ":a")))
  (is (= "[:a \":b\"]" (pr-str [:a ":b"])))
  (is (= "{:a 1}" (pr-str {:a 1})))
  (is (= ":a/b" (pr-str :a/b))))

(deftest keys-sets-and-hashes-keep-them-apart
  (is (= 1 (get {:a 1} :a)))
  (is (nil? (get {:a 1} ":a")))
  (is (nil? (get {":a" 1} :a)))
  (is (= 2 (count {:a 1 ":a" 2})))
  (is (= 2 (count #{:a ":a"})))
  (is (contains? #{:a} :a))
  (is (not (contains? #{:a} ":a")))
  (is (= [:a] (keys {:a 1})))
  (is (keyword? (first (keys (assoc {} :k 1)))))
  (is (= 1 (:a {:a 1})))
  (is (= [1 2] (mapv :a [{:a 1} {:a 2}])))
  (is (= 1 (get {[:a] 1} [(keyword "a")])))
  (is (not= (hash :a) (hash ":a")))
  (is (= (hash :a) (hash (keyword "a")))))

(deftest keywords-compare-among-keywords
  (is (neg? (compare :a :b)))
  (is (= [:a :b :c] (sort [:c :a :b]))))

(deftest read-string-and-ex-info-speak-keywords
  (is (= :a (read-string ":a")))
  (is (keyword? (read-string ":a/b")))
  (is (= {:a 1} (read-string "{:a 1}")))
  (is (= "m" (ex-message (ex-info "m" {}))))
  (is (= {:k 1} (ex-data (ex-info "m" {:k 1})))))

(deftest a-char-is-not-a-string
  (testing "equality and the predicates"
    (is (not (= \a "a")))
    (is (not (= "a" \a)))
    (is (= \a \a))
    (is (= \a (char 97)))
    (is (char? \a))
    (is (not (char? "a")))
    (is (not (string? \a)))
    (is (= 97 (int \a)))
    (is (= \A (char 65)))
    (is (= \newline (char 10)))
    (is (= \space (char 32)))
    (is (= \A \u0041))
    (is (= (char 255) \o377))
    (is (thrown? Exception (count \a))))
  (testing "a string's elements are chars"
    (is (= \h (first "hi")))
    (is (= [\h \i] (vec "hi")))
    (is (= [\h \i] (seq "hi")))
    (is (= \i (nth "hi" 1)))
    (is (= \i (get "hi" 1)))
    (is (nil? (get "hi" 5)))
    (is (= \i (last "hi")))
    (is (= \i (second "hi")))
    (is (= #{\a \b} (set "ab")))
    (is (= {\a 2 \b 1} (frequencies "aba")))
    (is (= "cba" (apply str (reverse "abc"))))
    (is (= [97 98] (mapv int "ab")))
    (is (= \é (first "é")))
    (is (= 1 (count (seq "é"))))))

(deftest a-char-prints-as-the-reader-reads-it
  (is (= "\\a" (pr-str \a)))
  (is (= "\\newline" (pr-str \newline)))
  (is (= "\\space" (pr-str \space)))
  (is (= "a" (str \a)))
  (is (= "ab" (str \a \b)))
  (is (= "[\\a \"a\"]" (pr-str [\a "a"])))
  (is (= "\\n" (char-escape-string \newline)))
  (is (nil? (char-escape-string \a)))
  (is (= "space" (char-name-string \space)))
  (is (nil? (char-name-string \a))))

(deftest chars-key-hash-and-compare-as-chars
  (is (= 2 (count {\a 1 "a" 2})))
  (is (= 1 (get {\a 1} \a)))
  (is (nil? (get {\a 1} "a")))
  ;; a char hashes as a char — eve's CHAR leaf, not the one-char string's. Clojure's hash VALUE (Character.hashCode,
  ;; (hash \x) 120) is not kept: Merkle Phase 2's ruled clean break, Q6 "no Murmur value preserved"
  ;; (docs/port-gap-closure/coordination/reports/merkle-phase2-report-2026-10-25.md: "(hash \a) is the fold of the CHAR
  ;; leaf (-1221631978), not the code point 97", proved three ways there). This row pinned 120 from 2026-10-22, before
  ;; the break (D68: -1202782450 on pairs c0ed2a39 and 756da5f9)
  (is (= -1221631978 (hash \a)))
  (is (not= (hash \x) (hash "x")))
  (is (= (hash \x) (hash (first "x"))))
  (is (neg? (compare \a \b)))
  (is (= [\a \b \c] (sort [\c \a \b])))
  (is (= :x (case \b \a :y \b :x :z)))
  (is (= \a (read-string "\\a")))
  (is (char? (read-string "\\newline")))
  (is (= \a ``\a))
  (is (= "-" (cs/replace "a" \a \-))))

(deftest a-string-counts-and-slices-in-chars
  (is (= 1 (count "é")))
  (is (= 2 (count "😀")))   ;; UTF-16 units, as Clojure (docs/binary-native.md §3.1, B1)
  (is (= 5 (count "héllo")))
  (is (= 3 (count "abc")))
  (is (= [1 1 3] (map count ["a" "é" "日本x"])))           ;; count as a value too
  (is (= "él" (subs "héllo" 1 3)))
  (is (= "llo" (subs "héllo" 2)))
  (is (= "😀b" (subs "a😀b" 1)))
  (is (= "😀" (subs "a😀b" 1 3)))
  (is (= "" (subs "abc" 3)))
  (is (thrown? Exception (subs "abc" 2 1)))
  (is (thrown? Exception (subs "abc" -1)))
  (is (thrown? Exception (subs "abc" 1 4)))
  (is (= 1 (cs/index-of "éa" "a")))
  (is (= 2 (cs/last-index-of "aéa" \a)))
  (is (nil? (cs/index-of "abc" "z")))
  (is (= \a (nth "éa" (cs/index-of "éa" "a"))))
  (is (= 4 (cs/index-of "héllo wörld" "o" 3)))              ;; from counts chars, the answer too (index-of/3)
  (is (= 4 (cs/index-of "héllo wörld" \o -1)))
  (is (nil? (cs/index-of "héllo wörld" "o" 9)))
  (is (= 2 (.-length "é")))                                 ;; its bytes, the byte ABI's view
  (testing "a wrong count is Clojure's arity error, as before the char rows"
    (is (thrown? Exception (subs "abc")))
    (is (thrown? Exception ((fn [f] (f "abc")) subs)))
    (is (thrown? Exception (count "a" "b")))))

(deftest a-host-method-takes-a-char-as-its-text
  ;; the host string methods are the byte view (vs/docs/abi.md §Bytes) and take a char where they take a string — its
  ;; text (MEASURED on the slices-3+4 builder 75510b2e: a char argument trapped; BASE answered, a char being a string)
  (is (= 1 (.indexOf "a-b" \-)))
  (is (= 3 (.lastIndexOf "a-b-c" \-)))
  (is (= "a_b" (.replace "a-b" \- \_)))
  (is (.includes "a-b" \-))
  (is (.startsWith "-ab" \-))
  (is (.endsWith "ab-" \-))
  (is (= 1 (.indexOf "aéb" \é)))
  (testing "a char index pairs with the char view (D69: the 2-arg dot forms count chars, as Clojure)"
    ;; this block pinned 2 — the host leg's BYTE index — until D69 routed a string receiver's 2-arg
    ;; .indexOf / .lastIndexOf to vs.core's char helpers (prog-h-jindex-of / prog-h-jlast-index-of)
    (is (= 1 (.indexOf "é-b" "-")))
    (is (= 1 (.lastIndexOf "é-b" "-")))
    (is (= "-b" (.substring "é-b" (.indexOf "é-b" "-"))))
    (is (= "-b" (subs "é-b" (cs/index-of "é-b" "-"))))))

(deftest keyword-fns-and-keys-destructuring
  (is (= :a (find-keyword "a")))
  (is (= :n/a (find-keyword "n" "a")))
  (is (= :n/a (find-keyword 'n/a)))
  (is (nil? (find-keyword "zz-never-made-a1")))
  (is (keyword-identical? :a :a))
  (is (not (keyword-identical? :a :b)))
  (is (not (keyword-identical? :a "a")))
  (is (thrown? Exception (keyword "abc" nil)))
  (is (= :x/abc (keyword "x" "abc")))
  (is (= 3 (let [{:keys [:a :b]} {:a 1 :b 2}] (+ a b))))
  (is (= 3 (let [{:keys [:x/y]} {:x/y 3}] y)))
  (is (= 4 (let [{:keys [x/z]} {:x/z 4}] z)))
  (testing "keyword of anything but a keyword, symbol or string is nil; ns and name are strings"
    (is (nil? (keyword 5)))
    (is (nil? (keyword \a)))
    (is (thrown? Exception (keyword 1 2)))
    (is (thrown? Exception (keyword "x" :y)))
    (is (= :y (keyword nil "y"))))
  (testing "a keyword or a char is not seqable"
    (is (thrown? Exception (first :a)))
    (is (thrown? Exception (first \a))))
  (testing "Keyword/find is find-keyword: it mints nothing"
    (is (= :kf-made-a1 (clojure.lang.Keyword/find "kf-made-a1")))
    (is (nil? (clojure.lang.Keyword/find "kf-never-made-a1")))
    (is (nil? (clojure.lang.Keyword/find "zz-ns-a1" "kf-made-a1")))))

(deftest a-string-reads-octal-escapes
  (is (= 3 (count "a\000b")))
  (is (= "a\u0000b" "a\000b"))
  (is (= "A" "\101"))
  (is (= "\u00ff" "\377"))
  (is (= "a\u00012" "a\0012")))   ;; three digits at most; a string LED by U+0001 is the symbol carrier (vs/docs/abi.md)
