(ns build-keys-test
  "W1-B gate suite for vs.toolchain.build-keys (IMPL-PLAN §3.3, §5 W1-B):
   the canonical encoding is order-free (insertion order, hash order and
   collection order never reach a key), every single action-key field —
   including one grant facet — moves the key when flipped, and a unit
   digest changes iff a member record digest changes. Cross-process
   determinism (the same corpus keyed in two fresh processes) is the
   check-action-key-determinism gate tool's proof; this suite pins the
   in-process half."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.build-keys :as bk]))

(deftest canonical-form
  (testing "scalars"
    (is (= "nil" (bk/canonical-edn nil)))
    (is (= "true" (bk/canonical-edn true)))
    (is (= "false" (bk/canonical-edn false)))
    (is (= "42" (bk/canonical-edn 42)))
    (is (= "-7" (bk/canonical-edn -7)))
    (is (= ":vs" (bk/canonical-edn :vs)))
    (is (= ":vs.toolchain/build-keys" (bk/canonical-edn :vs.toolchain/build-keys)))
    (is (= "mini.core" (bk/canonical-edn 'mini.core))))
  (testing "strings: explicit escaping, control characters as \\uXXXX"
    (is (= "\"plain\"" (bk/canonical-edn "plain")))
    (is (= "\"a\\\"b\"" (bk/canonical-edn "a\"b")))
    (is (= "\"a\\\\b\"" (bk/canonical-edn "a\\b")))
    (is (= "\"a\\nb\\rc\\td\"" (bk/canonical-edn "a\nb\rc\td")))
    (is (= "\"\\u0001\"" (bk/canonical-edn (str (char 1)))))
    (is (= "\"\\u001f\"" (bk/canonical-edn (str (char 31))))))
  (testing "collections: maps and sets sort by canonical encoding"
    (is (= "[]" (bk/canonical-edn [])))
    (is (= "{}" (bk/canonical-edn {})))
    (is (= "#{}" (bk/canonical-edn #{})))
    (is (= "[1 :a \"x\"]" (bk/canonical-edn [1 :a "x"])))
    (is (= "{:a 2 :b 1}" (bk/canonical-edn {:b 1 :a 2})))
    (is (= "#{:a :b}" (bk/canonical-edn #{:b :a})))
    (is (= "{:m {:a 1} :z [#{:q}]}" (bk/canonical-edn {:z [#{:q}] :m {:a 1}}))))
  (testing "no canonical form: non-integer numbers and unencodable values throw"
    (is (= :build-keys/non-integer-number
           (try (bk/canonical-edn 1.5) :no-throw
                (catch Exception e (:type (ex-data e))))))
    (is (= :build-keys/unencodable
           (try (bk/canonical-edn (fn [] 1)) :no-throw
                (catch Exception e (:type (ex-data e))))))))

(def base-action
  {:rule {:name :vs/compile :version 1}
   :tool {:id :vs/session :digest "aaaa"}
   :cmd ["vs" "compile" "src/mini/core.vs"]
   :env {"VS_ENGINE" "wasmtime" "TZ" "America/New_York"}
   :inputs ["1111" "2222"]
   :sister :vs
   :unit {:unit :ns :sister :vs :name 'mini.core}
   :grant {:caps #{"wasi:cli/environment" "wasi:filesystem/types"}
           :facets {"wasi:filesystem/types" {:access :read}}}})

(deftest order-independence
  (testing "the same logical action built in different insertion orders keys identically"
    (let [shuffled {:grant {:facets {"wasi:filesystem/types" {:access :read}}
                            :caps #{"wasi:filesystem/types" "wasi:cli/environment"}}
                    :unit {:name 'mini.core :sister :vs :unit :ns}
                    :sister :vs
                    :inputs ["2222" "1111"]
                    :env {"TZ" "America/New_York" "VS_ENGINE" "wasmtime"}
                    :cmd ["vs" "compile" "src/mini/core.vs"]
                    :tool {:digest "aaaa" :id :vs/session}
                    :rule {:version 1 :name :vs/compile}}]
      ;; canonical-edn itself is order-free for maps and sets (the :env and
      ;; :grant subtrees, built in different orders above); the :inputs
      ;; vector is ordered data, so its sorting is action-key's own step —
      ;; the key equality is the assertion that covers it.
      (is (= (bk/canonical-edn (:env base-action)) (bk/canonical-edn (:env shuffled))))
      (is (= (bk/canonical-edn (:grant base-action)) (bk/canonical-edn (:grant shuffled))))
      (is (= (bk/action-key base-action) (bk/action-key shuffled)))))
  (testing "a hash map assembled by assoc in two orders encodes identically"
    (let [a (assoc (assoc {} :z 1) :a 2)
          b (assoc (assoc {} :a 2) :z 1)]
      (is (= (bk/canonical-edn a) (bk/canonical-edn b))))))

(deftest field-flips-move-the-key
  (let [base (bk/action-key base-action)
        flips {:rule-name (assoc-in base-action [:rule :name] :vs/link)
               :rule-version (assoc-in base-action [:rule :version] 2)
               :tool-id (assoc-in base-action [:tool :id] :vs/other)
               :tool-digest (assoc-in base-action [:tool :digest] "aaab")
               :cmd (assoc base-action :cmd ["vs" "compile" "src/mini/other.vs"])
               :env-value (assoc-in base-action [:env "TZ"] "UTC")
               :env-added (assoc-in base-action [:env "EXTRA"] "1")
               :inputs (assoc base-action :inputs ["1111" "2223"])
               :sister (assoc base-action :sister :teavm)
               :unit (assoc-in base-action [:unit :name] 'mini.other)
               :grant-cap-added (update-in base-action [:grant :caps] conj "wasi:random/random")
               :grant-facet (assoc-in base-action [:grant :facets "wasi:filesystem/types" :access] :write)}]
    (doseq [[field variant] flips]
      (is (not= base (bk/action-key variant)) (str "flipping " field " must change the key")))))

(deftest unit-digests
  (let [u {:unit :ns :sister :vs :records ["r1" "r2" "r3"] :srcs ["s1" "s2"]}]
    (testing "member order never reaches the digest"
      (is (= (bk/unit-digest u)
             (bk/unit-digest (assoc u :records ["r3" "r1" "r2"] :srcs ["s2" "s1"])))))
    (testing "the digest changes iff a member digest changes"
      (is (not= (bk/unit-digest u) (bk/unit-digest (assoc u :records ["r1" "r2" "r4"]))))
      (is (not= (bk/unit-digest u) (bk/unit-digest (assoc u :records ["r1" "r2"]))))
      (is (not= (bk/unit-digest u) (bk/unit-digest (assoc u :srcs ["s1" "s3"]))))
      (is (not= (bk/unit-digest u) (bk/unit-digest (assoc u :unit :record))))
      (is (not= (bk/unit-digest u) (bk/unit-digest (assoc u :sister :teavm)))))))

(deftest digests
  (testing "bytes-digest is the sister native digest: FIPS 180-4 vector for \"abc\""
    (is (= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
           (bk/bytes-digest "abc"))))
  (testing "canonical-digest is stable and sensitive"
    (is (= (bk/canonical-digest {:a 1}) (bk/canonical-digest {:a 1})))
    (is (not= (bk/canonical-digest {:a 1}) (bk/canonical-digest {:a 2})))
    (is (= 64 (count (bk/canonical-digest {:a 1}))))))

(deftest string-escapes-one-scan
  (testing "canonical string escapes (W2-C overhead fix: one scan; the bytes are the pre-fix encoder's)"
    (is (= "\"abc\"" (bk/canonical-edn "abc")))
    (is (= "\"\"" (bk/canonical-edn "")))
    (is (= "\"a\\\"b\\\\c\\nd\\re\\tf\\u0001g\"" (bk/canonical-edn (str "a\"b\\c\nd\re\tf" (char 1) "g"))))
    (is (= "\"\\\"\"" (bk/canonical-edn "\"")))
    (is (= "[\"x\" \"y z\" :k nil]" (bk/canonical-edn ["x" "y z" :k nil])))
    (is (= "{:a \"1\" :b [2 3]}" (bk/canonical-edn {:b [2 3] :a "1"})))))
