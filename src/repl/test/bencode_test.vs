(ns bencode-test
  "vs.nrepl.bencode standalone: encodings by the spec, round trips, a frame split at every byte, malformed input.
   Run with VS_TEST_DIR=vs/repl/test vs/bin/vs test -v."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.nrepl.bencode :as b]))

(deftest encodes-by-the-spec
  (is (= "i42e" (b/encode 42)))
  (is (= "i-3e" (b/encode -3)))
  (is (= "i0e" (b/encode 0)))
  (is (= "5:hello" (b/encode "hello")))
  (is (= "0:" (b/encode "")))
  (is (= "l1:a1:be" (b/encode ["a" "b"])))
  (is (= "le" (b/encode [])))
  (is (= "de" (b/encode {})))
  (is (= "d2:id1:72:op4:evale" (b/encode {"op" "eval" "id" "7"})) "keys are written sorted")
  (is (= "d2:id1:7e" (b/encode {"id" "7" "session" nil})) "a nil value is left out")
  (is (= "d6:statusl4:doneee" (b/encode {:status ["done"]})) "a keyword key is its name")
  (is (= "l4:true5:falsee" (b/encode [true false]))))

(deftest byte-lengths-count-bytes
  (is (= "2:é" (b/encode "é")) "é is two UTF-8 bytes")
  (is (= "é" (b/decode-one "2:é")))
  (is (= "3:λ!" (b/encode "λ!")) "λ is two bytes")
  (is (= ["λ!" 7] (b/decode-one "l3:λ!i7ee"))))

(deftest decodes
  (is (= 42 (b/decode-one "i42e")))
  (is (= -3 (b/decode-one "i-3e")))
  (is (= "hello" (b/decode-one "5:hello")))
  (is (= ["a" 1 []] (b/decode-one "l1:ai1elee")))
  (is (= {"op" "eval" "code" "(+ 1 2)" "id" "1"} (b/decode-one "d4:code7:(+ 1 2)2:id1:12:op4:evale")))
  (is (= {"a" {"b" ["c"]}} (b/decode-one "d1:ad1:bl1:ceee"))))

(def messages
  [{"op" "clone" "id" "1"}
   {"op" "eval" "code" "(def x 1) (str \"a:b\" x)" "session" "vs-1" "id" "2" "ns" "user"}
   {"id" "2" "status" ["done"] "value" "\"a:b1\"" "ns" "user"}
   {"completions" [{"candidate" "map" "type" "function"} {"candidate" "mapv" "type" "function"}] "status" ["done"]}
   {"n" 12345 "neg" -7 "empty" "" "list" [] "map" {}}])

(deftest round-trips
  (doseq [m messages]
    (is (= m (b/decode-one (b/encode m))))))

(deftest a-stream-of-messages-decodes-in-order
  (let [wire (apply str (map b/encode messages))
        [vs rest] (b/decode wire)]
    (is (= messages vs))
    (is (= "" rest))))

(deftest a-frame-split-at-every-byte-waits-for-the-rest
  ;; two messages on the wire, cut at every position: the first read yields the complete messages before the cut,
  ;; the rest arrives in the second read and the receiver's tail plus it yields the others
  (let [wire (str (b/encode (nth messages 1)) (b/encode (nth messages 3)))]
    (doseq [cut (range 0 (inc (count wire)))]
      (let [[vs1 tail] (b/decode (subs wire 0 cut))
            [vs2 tail2] (b/decode (str tail (subs wire cut)))]
        (is (= [(nth messages 1) (nth messages 3)] (into vs1 vs2)) (str "cut at " cut))
        (is (= "" tail2))))))

(deftest a-partial-frame-is-kept-not-lost
  (is (= [[] "d2:op"] (b/decode "d2:op")))
  (is (= [[] "12"] (b/decode "12")) "a length prefix cut before its colon")
  (is (= [[{"op" "x"}] "i4"] (b/decode "d2:op1:xei4"))))

(deftest malformed-input-throws
  (is (thrown? Exception (b/decode "x")))
  (is (thrown? Exception (b/decode "i4xe")))
  (is (thrown? Exception (b/decode "die")) "a dictionary key must be a byte string")
  (is (thrown? Exception (b/decode "ie")) "an integer needs digits")
  (is (thrown? Exception (b/decode-one "i1ei2e")) "decode-one: trailing bytes"))
