;; vs-test-timeout: 180
(ns jar-consumer-caps-test
  "W7-A consumer side (IMPL-PLAN §3.7, W7-A gate; W4-D drift + budgets): a dependency vs_wasm_jar's
   META-INF/vs/caps.edn enters a consumer project's world as LEAF FACTS, without re-analysis; a dep
   update that widens its caps diffs in the consumer's bazel.lock.edn; a consumer program whose world
   widens past its budget fails the D2 lockfile gate naming the capability."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))

(defn- slurp-try [a b]
  (try (slurp a) (catch Exception e (slurp b))))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(def mini-lock
  (model/read-lock
   (slurp-try "test-fixtures/build/mini/bazel.lock.edn"
              "/test-fixtures/build/mini/bazel.lock.edn")))

(def dep "//src/mini:mini.core")
(def app "//app:main")
(def dep-caps (get-in mini-lock [:caps dep]))

(def jar-v1 (jar/pack-jar mini-lock dep "mini.core" {:vs "mini.core.vs-leg"}))
(def jar-v2 (jar/pack-jar (update-in mini-lock [:caps dep :vs] conj "wasi:sockets/tcp")
                          dep "mini.core" {:vs "mini.core.vs-leg"}))

(def leaf-v1 (model/jar-leaf (jar/jar-caps jar-v1) (jar/jar-digest jar-v1)))
(def leaf-v2 (model/jar-leaf (jar/jar-caps jar-v2) (jar/jar-digest jar-v2)))

(def app-own {:vs #{"wasi:cli/stdout"}})
(def app-manifest {app {:vs {:proven (:vs app-own) :headroom #{}}}})
(def app-lock {:resolved {} :targets {} :caps {app app-own} :generated-digest "0"})
(def app-config
  {:bazel/version 1 :module {:name "consumer" :version "0"}
   :targets [{:label app :rule :vs_binary
              :caps {:vs (into (:vs app-own) (:vs dep-caps))}}]})

(def lock-v1 (model/lock-with-jar-deps app-lock [leaf-v1] {app [dep]}))
(def lock-v2 (model/lock-with-jar-deps app-lock [leaf-v2] {app [dep]}))

(deftest jar-caps-are-leaf-facts
  (testing "the leaf is exactly the producer lockfile's proven sets, pinned by the jar digest"
    (is (= dep (:label leaf-v1)))
    (is (= dep-caps (:caps leaf-v1)))
    (is (= (jar/jar-digest jar-v1) (:sha256 leaf-v1)))
    (is (not= (:sha256 leaf-v1) (:sha256 leaf-v2))))
  (testing "a bad manifest is refused, never guessed at"
    (is (= :build-model/bad-jar-caps (:type (ex-data (thrown (fn [] (model/jar-leaf {:label dep} "x")))))))
    (is (= :build-model/bad-jar-caps
           (:type (ex-data (thrown (fn [] (model/jar-leaf {:vs/manifest 1 :label "not a label" :caps dep-caps} "x")))))))
    (is (= :build-model/unknown-capability
           (:type (ex-data (thrown (fn [] (model/jar-leaf {:vs/manifest 1 :label dep :caps {:vs #{"wasi:nope/nope"}}} "x")))))))))

(deftest consumer-world-includes-jar-caps-without-reanalysis
  (testing "world = own proven ∪ the jar's leaf sets, leg by leg"
    (let [w (model/consumer-world app-own {dep (:caps leaf-v1)} [dep])]
      (is (= (into (:vs app-own) (:vs dep-caps)) (:vs w)))
      (is (contains? (:vs w) "wasi:cli/stdout"))))
  (testing "an unknown jar dep is a hard error"
    (is (= :build-model/unresolved-dep
           (:type (ex-data (thrown (fn [] (model/consumer-world app-own {} [dep])))))))))

(deftest consumer-lock-ingests-and-verifies
  (testing "the jar label's sets and digest enter the consumer lock; the consumer's :caps is its world"
    (is (= dep-caps (get-in lock-v1 [:caps dep])))
    (is (= {:jar-sha256 (:sha256 leaf-v1)} (get-in lock-v1 [:resolved dep])))
    (is (= [dep] (get-in lock-v1 [:targets app :jar-deps])))
    (is (= (into (:vs app-own) (:vs dep-caps)) (get-in lock-v1 [:caps app :vs]))))
  (testing "check-build-lock's verification passes against the consumer's own packaging manifest"
    (is (= [] (model/lock-manifest-problems lock-v1 app-manifest)))
    (is (= [] (model/verify-lock {:lock-text (model/lock->text lock-v1)
                                  :manifest-text (pr-str app-manifest)})))
    (is (= [] (model/lock-caps-problems app-config (:caps lock-v1)))))
  (testing "a recorded jar dep with no leaf in the lock is a verify failure naming the dep"
    (let [bad (assoc-in app-lock [:targets app :jar-deps] [dep])
          ps (model/verify-lock {:lock-text (model/lock->text bad) :manifest-text (pr-str app-manifest)})]
      (is (some (fn [p] (has-sub p (str "jar dep " dep " has no jar leaf"))) ps)))))

(deftest dep-widening-diffs-in-consumer-lock
  (testing "the dep jar widening by wasi:sockets/tcp shows under the jar label and under the consumer"
    (is (= {:added [{:label app :leg :vs :capability "wasi:sockets/tcp"}
                    {:label dep :leg :vs :capability "wasi:sockets/tcp"}]
            :removed []}
           (model/caps-diff (:caps lock-v1) (:caps lock-v2)))))
  (testing "the consumer program's world now widens past its budget: the D2 lockfile gate names it"
    (is (= [{:label app :leg :vs :capability "wasi:sockets/tcp" :problem :program-over-budget}]
           (model/lock-caps-problems app-config (:caps lock-v2))))
    (let [ps (model/verify-lock {:lock-text (model/lock->text lock-v2)
                                 :config-text nil
                                 :manifest-text (pr-str app-manifest)})]
      (is (= [] ps) "without the consumer's config the lock is self-consistent; the budget gate needs the config")))
  (testing "a stale consumer lock (v1 world, v2 jar leaf) is a caps-mismatch, not a silent pass"
    (let [stale (assoc-in lock-v1 [:caps dep] (:caps leaf-v2))]
      (is (= [:caps-mismatch] (mapv :problem (model/lock-manifest-problems stale app-manifest)))))))
