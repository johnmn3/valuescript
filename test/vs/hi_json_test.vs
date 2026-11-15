;; work: L15 host-interop · constraint: C12, gap G15
;; vs.cljs.json is the hostless JSON codec (vs/src/vs/cljs/json.vs): read-str answers string-keyed maps, vectors,
;; decoded \u escapes and throws a catchable ex-info on malformed text; write-str answers JSON.stringify's text.
;; Replaces HI-G15-01/02/03: the `js/JSON` spelling C1 refuses and a `tried` helper that discarded the value.
(ns hi-json-test
  "L15 C12: the pure-.vs JSON codec."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cljs.json :as json]))

(deftest hi-c12-json-read-str
  (is (= {"a" 1 "b" [true nil "x"]} (json/read-str "{\"a\":1,\"b\":[true,null,\"x\"]}")))
  (is (= "héllo" (json/read-str "\"h\\u00e9llo\"")))
  (is (= [1 2] (json/read-str "  [1, 2]  ")))
  (let [e (try (json/read-str "{bad") (catch :default e e))]
    (is (= "JSON: expected a string key at position 1" (ex-message e)))))

(deftest hi-c12-json-write-str
  (is (= "{\"a\":1,\"b\":[true,null,\"x\"]}" (json/write-str {"a" 1 "b" [true nil "x"]})))
  (is (= "\"héllo\"" (json/write-str "héllo")))
  (is (= "{\"k\":\"v\"}" (json/write-str {:k :v}))))

(deftest json-read-str-strings
         (testing
           "a string with no escape is cut whole: plain, non-ASCII, empty, long"
           (is (= "aéb 𝄞" (json/read-str "\"aéb 𝄞\"")))
           (is (= {"body" "QUJD" "k" ""}
                  (json/read-str "{\"body\":\"QUJD\",\"k\":\"\"}")))
           (let [big (apply str (repeat 20000 "QUJDRA=="))]
             (is (= big (json/read-str (str "\"" big "\""))))
             (is (= ["a" big "b"]
                   (json/read-str (json/write-str ["a" big "b"]))))))
         (testing
           "a string holding an escape is read a character at a time: each escape, a surrogate pair, a lone one"
           (is (= "a\"b\\c/d\ne\tf\rg\bh\fi"
                  (json/read-str "\"a\\\"b\\\\c\\/d\\ne\\tf\\rg\\bh\\fi\"")))
           (is (= "𝄞" (json/read-str "\"\\ud834\\udd1e\"")))
           (is (= (str "x" (char 65533)) (json/read-str "\"x\\ud834\"")))
           (is (= ["q\"" "plain"] (json/read-str "[\"q\\\"\",\"plain\"]"))))
         (testing
           "an unterminated string fails at its opening quote, with or without an escaped quote inside"
           (is (= "JSON: unterminated string at position 0"
                  (ex-message (try
                                (json/read-str "\"abc")
                                (catch :default e e)))))
           (is (= "JSON: unterminated string at position 0"
                  (ex-message (try
                                (json/read-str "\"ab\\\"")
                                (catch :default e e)))))))
