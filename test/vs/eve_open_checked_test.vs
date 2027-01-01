;; vs-test-timeout: 1200 — a program composing eve; eve_deref_test.vs measured 7.5-11.8 min for one at one worker on a 4-core box
(ns eve-open-checked-test
  "vs.flat's checked door takes the bytes vs.flat writes, and nothing a sender adds to them.

   Header flag bit 1 of a packed chunk says that the root's hash and content digest lie in the 40 bytes after the
   header; the door read it as \"the chunk ends in its own SHA-256\" and refused every chunk pack writes
   (:digest-mismatch). It also took byte arrays alone, and the bytes of a packed value are a binary here (:not-bytes).
   The digest is the sender's word: the door switches it off, so = asks the content."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.flat :as flat]
            [vs.flat.check :as check]
            [vs.flat.chunk]))

(defn opened
  "the value the checked door lets through, or the name of its refusal"
  [bs]
  (try (flat/open (check/checked-bytes (flat/open-checked bs)))
       (catch Exception e (or (:check (ex-data e)) (ex-message e)))))

(defn as-array "the same bytes as a byte array" [b]
  (byte-array (mapv (fn [i] (unchecked-byte (binary-ubyte b i))) (range (count b)))))

(def values
  [[1 2 3] {:a 1 :b {:c [true nil 2.5]}} #{:x :y} {[1 2] :k} [] {} (vec (range 3000))
   {:tags #{"a" "b"} :rows [{:id 1 :n "x"} {:id 2 :n "y"}]}])

(deftest the-door-takes-what-pack-writes
  (doseq [v values]
    (let [bs (flat/bytes (flat/pack v))]
      (testing "the bytes of the value" (is (= v (opened bs))))
      (testing "as a byte array" (is (= v (opened (as-array bs))))))))

(deftest a-digest-is-the-senders-word
  (testing "one value's hash and digest on another value's content: the two do not come out equal"
    (let [mine (flat/bytes (flat/pack [1 2 3])) other (flat/bytes (flat/pack [1 2 4]))
          forged (byte-array (mapv (fn [i] (unchecked-byte (binary-ubyte (if (<= 32 i 71) mine other) i)))
                                   (range (count other))))
          got (opened forged)]
      (is (= [1 2 4] got))
      (is (not= (flat/open mine) got)))))

(deftest a-damaged-chunk-is-refused-by-name
  (let [bs (as-array (flat/bytes (flat/pack {:a [1 2 3]})))
        hurt (fn [at v] (let [c (byte-array (seq bs))] (aset c at (unchecked-byte v)) c))]
    (is (= :bad-magic (opened (hurt 0 0))))
    (is (= :unknown-kind (opened (hurt 5 9))))
    (is (= :root-out-of-range (opened (hurt 13 255))))
    (is (= :not-bytes (opened "EVS1")))))
