;; vs-test-timeout: 180
(ns build-jar-test
  "W7 PREP (item 12; IMPL-PLAN §3.7): the vs_wasm_jar packs META-INF/vs/caps.edn
   from the lockfile's proven :caps (W4-D shape). The miniature fixture's jar
   caps equal bazel.lock.edn :caps for each target; two packs are
   byte-identical; a missing or unproven lockfile entry is a hard error."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))

(defn- slurp-try [a b]
  (try (slurp a) (catch Exception e (slurp b))))

(defn- label-ns [label]
  (loop [i (dec (count label))]
    (cond (< i 0) label
          (= (.charCodeAt label i) 58) (subs label (inc i))
          :else (recur (dec i)))))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(def mini-lock
  (model/read-lock
   (slurp-try "test-fixtures/build/mini/bazel.lock.edn"
              "/test-fixtures/build/mini/bazel.lock.edn")))

(def mini-core-legs {:vs "mini.core.vs-leg" :clj "mini.core.clj-leg" :lpy "mini.core.lpy-leg"})
(def mini-app-legs {:vs "mini.app.vs-leg"})
(def mini-unused-legs {:vs "mini.unused.vs-leg"})

(deftest crc32-iso
  (testing "CRC-32 of ASCII 123456789 is the ISO 3309 golden 0xCBF43926"
    (is (= 3421780262 (jar/crc32 "123456789")))))

(deftest mini-caps-equal-lockfile
  (testing "mini.core caps.edn :caps equals the lockfile's proven :caps for that label"
    (let [j (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" mini-core-legs)
          caps (jar/jar-caps j)
          proven (get-in mini-lock [:caps "//src/mini:mini.core"])]
      (is (= proven (:caps caps)))
      (is (= "//src/mini:mini.core" (:label caps)))
      (is (= 1 (:vs/manifest caps)))
      (is (= proven (jar/proven-caps mini-lock "//src/mini:mini.core" [:vs :clj :lpy])))
      (is (= (:vs proven) (get-in caps [:namespaces "mini.core" :vs :proven])))
      (is (= (:clj proven) (get-in caps [:namespaces "mini.core" :clj :proven])))
      (is (= (:lpy proven) (get-in caps [:namespaces "mini.core" :lpy :proven])))
      (is (= (reduce (fn [a s] (into a s)) #{} (vals proven)) (:aggregate-world caps)))))
  (testing "mini.app (a program, :vs only) matches the lockfile entry"
    (let [j (jar/pack-jar mini-lock "//src/mini:mini.app" "mini.app" mini-app-legs)
          caps (jar/jar-caps j)]
      (is (= (get-in mini-lock [:caps "//src/mini:mini.app"]) (:caps caps)))))
  (testing "mini.unused matches the lockfile entry"
    (let [j (jar/pack-jar mini-lock "//src/mini:mini.unused" "mini.unused" mini-unused-legs)
          caps (jar/jar-caps j)]
      (is (= (get-in mini-lock [:caps "//src/mini:mini.unused"]) (:caps caps)))))
  (testing "every miniature :caps label packs with caps.edn equal to the lock entry"
    (doseq [label (sort (keys (:caps mini-lock)))]
      (let [row (get-in mini-lock [:caps label])
            legs (into {} (map (fn [leg] [leg (str label "/" (name leg))]) (keys row)))
            caps (jar/jar-caps (jar/pack-jar mini-lock label (label-ns label) legs))]
        (is (= row (:caps caps)))))))

(deftest jar-byte-deterministic
  (testing "two packs of mini.core are the same bytes and the same sha256"
    (let [a (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" mini-core-legs)
          b (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" mini-core-legs)]
      (is (= a b))
      (is (= (sha/hex a) (sha/hex b)))
      (is (= (jar/jar-digest a) (jar/jar-digest b)))
      (is (= 64 (count (jar/jar-digest a))))))
  (testing "two packs of mini.app are the same bytes"
    (let [a (jar/pack-jar mini-lock "//src/mini:mini.app" "mini.app" mini-app-legs)
          b (jar/pack-jar mini-lock "//src/mini:mini.app" "mini.app" mini-app-legs)]
      (is (= a b))
      (is (= (sha/hex a) (sha/hex b)))))
  (testing "the packed jar is a readable STORE zip with caps.edn and each leg"
    (let [j (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" mini-core-legs)
          ents (jar/jar-entries j)]
      (is (= ["META-INF/vs/caps.edn" "clj/mini.core.clj.leg" "lpy/mini.core.lpy.leg" "vs/mini.core.vs.leg"]
             (vec (sort (keys ents)))))
      (is (= "mini.core.vs-leg" (get ents "vs/mini.core.vs.leg")))
      (is (= "mini.core.clj-leg" (get ents "clj/mini.core.clj.leg")))
      (is (= "mini.core.lpy-leg" (get ents "lpy/mini.core.lpy.leg"))))))

(deftest missing-or-unproven-is-hard-error
  (testing "a missing lockfile is a hard error"
    (let [e (thrown (fn [] (jar/pack-jar nil "//src/mini:mini.core" "mini.core" mini-core-legs)))]
      (is (= :build-jar/missing-lock (:type (ex-data e))))
      (is (has-sub (ex-message e) "missing lockfile"))))
  (testing "a lock with no :caps key is a hard error"
    (let [e (thrown (fn [] (jar/pack-jar {:resolved {}} "//src/mini:mini.core" "mini.core" mini-core-legs)))]
      (is (= :build-jar/missing-lock (:type (ex-data e))))))
  (testing "a label absent from lock :caps is a hard error"
    (let [e (thrown (fn [] (jar/pack-jar mini-lock "//src/mini:no-such" "no-such" {:vs "x"})))]
      (is (= :build-jar/missing-lock-entry (:type (ex-data e))))
      (is (has-sub (ex-message e) "missing lockfile entry"))
      (is (= "//src/mini:no-such" (:label (ex-data e))))))
  (testing "a requested leg with no proven set is a hard error"
    (let [e (thrown (fn [] (jar/pack-jar mini-lock "//src/mini:mini.app" "mini.app" {:vs "x" :lpy "y"})))]
      (is (= :build-jar/unproven-lock-entry (:type (ex-data e))))
      (is (has-sub (ex-message e) "unproven lockfile entry"))
      (is (= "//src/mini:mini.app" (:label (ex-data e))))
      (is (= :lpy (:leg (ex-data e))))))
  (testing "an empty proven set is proven, not an error"
    (let [lock {:caps {"//fx:empty" {:vs #{}}}}
          caps (jar/jar-caps (jar/pack-jar lock "//fx:empty" "empty" {:vs ""}))]
      (is (= {:vs #{}} (:caps caps)))
      (is (= #{} (get-in caps [:namespaces "empty" :vs :proven]))))))
