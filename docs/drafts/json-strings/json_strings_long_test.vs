(ns json-strings-long-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]))
;; JSON strings either side of the 128 bytes at which the writer changes from a character walk to the runtime's search and
;; replace, and the reader's walk from quote to backslash. Passes on json.vs before and after docs/drafts/json-strings.

(def hex "0123456789abcdef")
(defn- esc [c]   ;; the JSON text of character c, spelled out here and not taken from the writer
  (let [i (int c)]
    (cond (= i 34) "\\\"" (= i 92) "\\\\" (= i 10) "\\n" (= i 13) "\\r" (= i 9) "\\t" (= i 8) "\\b" (= i 12) "\\f"
          (< i 32) (str "\\u00" (nth hex (quot i 16)) (nth hex (rem i 16)))
          :else (str c))))
(defn- xs [n] (apply str (repeat n \x)))
(defn- message [t] (try (json/read-str t) :no-throw (catch :default e (ex-message e))))

(deftest every-escape-at-every-length
  (doseq [n [0 1 125 126 127 128 129 300 5000]
          i (concat (range 33) [34 47 92 127 233 8232 65533])
          :let [c (char i)]]
    (testing (str "character " i " beside " n)
      (doseq [[s want] [[(str c (xs n)) (str "\"" (esc c) (xs n) "\"")]
                        [(str (xs n) c) (str "\"" (xs n) (esc c) "\"")]
                        [(str (xs n) c c "y") (str "\"" (xs n) (esc c) (esc c) "y\"")]]]
        (is (= want (json/write-str s)))
        (is (= s (json/read-str want)))))))

(deftest escapes-together
  ;; an escape's own backslash is never escaped again, whatever stands beside it
  (let [all (apply str (concat (map char (range 32)) ["\"\\\\\"\\n\\u0041/é€😀"]))]
    (doseq [n [0 1 200 6000]]
      (let [s (str all (xs n) all) t (str "\"" (str/join (map esc all)) (xs n) (str/join (map esc all)) "\"")]
        (is (= t (json/write-str s)))
        (is (= s (json/read-str t)))))))

(deftest empty-text (is (= "\"\"" (json/write-str ""))) (is (= "" (json/read-str "\"\""))))

(deftest surrogates-read
  (doseq [n [0 200]]
    (let [p (xs n) r (fn [t] (json/read-str (str "\"" p t "z\"")))]
      (is (= (str p "😀z") (r "\\ud83d\\ude00")))
      (is (= (str p "😀z") (r "\\uD83D\\uDE00")))
      (is (= (str p (char 65533) "z") (r "\\ud83d")))
      (is (= (str p (char 65533) "z") (r "\\ude00")))
      (is (= (str p (char 65533) "Az") (r "\\ud83d\\u0041")))
      (is (= (str p (char 65533) (char 65533) "z") (r "\\ud83d\\ud83d")))
      (is (= (str p (char 65533) "\nz") (r "\\ud83d\\n")))
      (is (= (str p (char 0) "z") (r "\\u0000"))))))

(deftest malformed
  (is (= "JSON: unterminated string at position 0" (message "\"abc\\\\")))
  (is (= "JSON: unterminated string at position 0" (message "\"abc\\n")))
  (is (= "JSON: unterminated string at position 1" (message (str "[\"" (xs 300) "\\\""))))
  (is (= "JSON: bad escape at position 4" (message "\"abc\\q\"")))
  (is (= "JSON: bad \\u escape at position 4" (message "\"abc\\u12\"")))
  (is (= "JSON: bad \\u escape at position 1" (message "\"\\uzzzz\""))))

(deftest keys
  (let [long-key (str (xs 200) "\"\n")]
    (is (= (str "{\"" (xs 200) "\\\"\\n\":1}") (json/write-str {long-key 1})))
    (is (= {long-key 1} (json/read-str (json/write-str {long-key 1})))))
  (is (= "{\"7\":1}" (json/write-str {7 1})))
  (is (= "{\"\":1}" (json/write-str {nil 1})))
  (is (= "{\"b\":2}" (json/write-str {:a/b 2}))))
