;; vs-test-timeout: 180
;; gaps: TS-UN.2
(ns un-front-bytes-test
  "Unit N of docs/type-system/PLAN.md (docs/type-system/UN-one-number-system.md §3 N.4.7, the ledger's N.4 entry): two
   front sources, unmarked, keep their answers.
   - vs.toolchain.bytes (and bake.vs's copy of it): bytes as strings of one byte each. Its byte table wrote (byte b),
     which unmarked is the checked cast and throws past 127; it is vs.core/byte now. Its cuts and counts run beside
     .charCodeAt, which answers bytes in every namespace, so they are byte-subs and byte-count: a UTF-8 lead byte is
     a byte, never a character.
   - vs.cljs.json: positions are bytes for the same reason, and a number is written as JavaScript writes it
     (js-number-str), since (str 5.0) is \"5.0\" in a user namespace.
   Red until L1's pair: the byte functions are N.1 vocabulary."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.cljs.json :as json]))

(b/init-bytes!)

(deftest the-byte-table-holds-every-byte
  (is (= (range 256) (map (fn [i] (.charCodeAt (b/byte-str i) 0)) (range 256))))
  (is (= [1 1 1] (map (fn [i] (.-length (b/byte-str i))) [0 127 255])))
  (is (= [200 3 0 0] (let [s (b/join-bytes [(b/byte-str 200) (b/byte-str 3) (b/zeros 2)])]
                       (map (fn [i] (.charCodeAt s i)) (range 4))))))

(deftest the-byte-layer-counts-bytes
  (testing "a two-byte character is two bytes to cmp-bytes, the sort and LEB lengths"
    (is (= 1 (b/cmp-bytes "é" "z")) "0xC3 sorts after 0x7A")
    (is (= ["a" "z" "é"] (b/sort-strings ["é" "z" "a"])))
    (is (= 4 (.-length (b/join-bytes ["é" "é"])))))
  (testing "LEB128 and the 32-bit readers answer as the marked layer did"
    (is (= [127] (map (fn [i] (.charCodeAt (b/sleb -1) i)) (range 1))))
    (is (= [229 142 38] (let [s (b/uleb 624485)] (map (fn [i] (.charCodeAt s i)) (range 3)))))
    (is (= -1 (b/i32-at (b/i32-bytes -1) 0)))
    (is (= 4294967295 (b/u32-at (b/i32-bytes 4294967295) 0)))))

(deftest the-byte-layer-reads-json
  (is (= [["k" "é"] ["n" [1 -2]] ["u" "é"]] (b/json-read "{\"k\": \"é\", \"n\": [1, -2], \"u\": \"\\u00e9\"}" 0)))
  (is (= "é" (b/jget (b/json-read "{\"é\":\"é\"}" 0) "é"))))

(deftest json-reads-at-byte-positions
  (is (= {"é" "aé" "n" [1.0 2.5]} (json/read-str "{\"é\":\"a\\u00e9\",\"n\":[1,2.5]}")))
  (is (= ["ünï" true nil] (json/read-str "[\"ünï\", true, null]")))
  (is (= "x\"é" (json/read-str "\"x\\\"é\""))))

(deftest json-writes-numbers-as-javascript
  (is (= "[5,1e+21,null,0.5,0,-2.5,42]" (json/write-str [5.0 1e21 ##NaN 0.5 -0.0 -2.5 42])))
  (is (= "{\"é\":\"a\\nb\"}" (json/write-str {"é" "a\nb"})))
  (is (= ["5" "100000000000000000000" "1.5e-7" "Infinity"] (mapv json/js-number-str [5.0 1e20 1.5e-7 ##Inf]))))
