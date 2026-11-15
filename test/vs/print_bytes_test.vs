(ns print-bytes-test
  (:require [clojure.test :refer [deftest is testing]]))
;; UP1 A2: a user namespace's `byte` is Clojure's checked cast; the one-byte string of vs/docs/abi.md §Bytes is
;; `vs.core/byte` (MEASURED on chain s6: (byte 233) threw "Value out of range for byte: 233")

;; FIXES-d2a.md D2a: strings are byte strings (vs/docs/abi.md §Bytes, one character per byte 0–255), so the printers
;; copy every byte they do not escape exactly as it is — `"` and `\` and the C0 controls escaped (\n \t \r \b \f,
;; \u00XX for the rest), nothing else. MEASURED before: pr-str re-encoded each byte >= 0x80 as a Latin-1 code point
;; (`é` = c3 a9 printed as c3 83 c2 a9), so `(= m (read-string (pr-str m)))` was false for any non-ASCII string;
;; .charAt / nth / get of such a byte answered the same two-byte encoding. UP1 A1: a string's elements are CHARS (a
;; value class of its own), read off its UTF-8 — a char prints as the reader reads it, `\é`.

(defn- bs [s] (vec (map (fn [i] (.charCodeAt s i)) (range (.-length s)))))   ;; the bytes of s

(def e-acute (bytes (vs.core/byte 195) (vs.core/byte 169)))            ;; é in UTF-8
(def cjk (bytes (vs.core/byte 228) (vs.core/byte 184) (vs.core/byte 173)))     ;; 中 in UTF-8
(def q (bytes (vs.core/byte 34)))

(deftest pr-str-copies-bytes
  (is (= [34 195 169 34] (bs (pr-str e-acute))))
  (is (= (bytes q e-acute cjk "z" q) (pr-str (bytes e-acute cjk "z"))))
  (is (= [34 255 128 127 34] (bs (pr-str (bytes (vs.core/byte 255) (vs.core/byte 128) (vs.core/byte 127))))))
  (is (= "\"a\\tb\\nc\\\"d\\\\e\"" (pr-str "a\tb\nc\"d\\e")))
  (is (= "\"\\u0000\\u001f\"" (pr-str (bytes (vs.core/byte 0) (vs.core/byte 31))))))

(deftest nested-in-collections
  (is (= [123 58 98 32 34 195 169 34 125] (bs (pr-str {:b e-acute}))))
  (is (= (apply bytes ["[" q e-acute q " " q cjk q "]"]) (pr-str [e-acute cjk])))
  (is (= (bytes "#{" q e-acute q "}") (pr-str #{e-acute})))
  (is (= (bytes "(" q e-acute q ")") (pr-str (list e-acute))))
  (is (= (bytes "(" q e-acute q ")") (pr-str (map identity [e-acute]))))
  (is (= (bytes "[" q e-acute q "]") (str [e-acute])))
  (is (= (bytes "{:k [" q e-acute q "]}") (pr-str {:k [e-acute]}))))

(deftest every-printer
  (is (= (bytes q e-acute q "\n") (prn-str e-acute)))
  (is (= e-acute (print-str e-acute)))
  (is (= (bytes e-acute "\n") (println-str e-acute)))
  ;; print / println render as *print-readably* nil does (Clojure's print binds it): a string nested in a collection
  ;; prints bare, its bytes as they are (UP1 C6; these two read `["é"]`, the sink's pr-str rendering, before it)
  (is (= (bytes "[" e-acute "]\n") (println-str [e-acute])))
  (is (= (bytes "[" e-acute "]") (print-str [e-acute])))
  (is (= e-acute (str e-acute)))
  (is (= (bytes ":" e-acute) (pr-str (keyword e-acute))))
  (is (= (bytes "[" e-acute " :" cjk "]") (pr-str [(symbol e-acute) (keyword cjk)])))
  (is (= (bytes ":" e-acute) (str (keyword e-acute)))))

(deftest characters
  (testing "a character is a char of one code point (UP1 A1); printed in a collection, as the reader reads it"
    (is (= \é (char 233)))
    (is (= e-acute (str (char 233))))
    (is (= (bytes "[\\" e-acute " \\a]") (pr-str [(char 233) \a])))
    (is (= (bytes "(\\" e-acute " \\z)") (pr-str (seq (bytes e-acute "z"))))))
  (testing "the reader: a literal character past ASCII is its whole UTF-8 sequence"
    (is (= e-acute (str \é)))
    (is (= cjk (str \中)))
    (is (= [e-acute cjk "a"] (mapv str [\é \中 \a])))
    (is (= (bytes "[\\" e-acute "]") (pr-str [\é])))
    (is (= [\é "x"] (read-string (bytes "[\\" e-acute " \"x\"]"))))))

(deftest character-access-is-by-character
  (is (= \é (.charAt e-acute 0)))
  (is (= \é (nth e-acute 0)))
  (is (= \é (get e-acute 0)))
  (is (nil? (get e-acute 1)))
  (is (= [195 169] (bs (str (nth e-acute 0)))))
  (is (= [228 184 173] (bs (str (.charAt cjk 0))))))

(deftest read-string-round-trips
  (let [m (read-string (bytes "{:b " q e-acute q "}"))]
    (is (= e-acute (:b m)))
    (is (= m (read-string (pr-str m)))))
  (let [v [e-acute {:k cjk} #{(bytes "x" (vs.core/byte 255))} (list (bytes (vs.core/byte 128) (vs.core/byte 10) (vs.core/byte 34)))]]
    (is (= v (read-string (pr-str v)))))
  (testing "every byte, escaped or copied, reads back"
    (let [all (apply bytes (map vs.core/byte (range 256)))]
      (is (= 256 (count all)))
      (is (= all (read-string (pr-str all)))))))
