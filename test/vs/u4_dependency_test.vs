;; vs-test-timeout: 180
;; gaps: TS-U4.8
(ns u4-dependency-test
  "Unit 4 (docs/type-system/U4-capabilities.md §2.10) — a dependency's capability set is recomputed, not trusted
   (PLAN.md §4.1; release-model G8). TS-U4.8: vs.toolchain.caps/check-jar! recomputes every record's row from the jar's
   own records in the untrusted mode. A leaf spelling a host name counts, so it over-approximates and never
   under-approximates. It refuses a jar whose META-INF/vs/caps.edn or caps lines understate that reach, naming the
   record and the capability, and it holds the recomputed reach to the consumer's budget.
   Moved from test/xfail/type-system/u4/ in the commit that wrote check-jar! (unit 4 step 10's toolchain half). Before
   it, build_model.vs jar-leaf and consumer-world took caps.edn as leaf facts without re-analysis
   (test/vs/jar_consumer_caps_test.vs:3-6), so a jar claiming {:vs #{}} was believed. They still do: jar-leaf-checked
   is check-jar! in front of jar-leaf (build_model.vs cannot require vs.toolchain.caps, which requires build-jar and
   so build-model, so the check sits in caps.vs). jar-leaf has no production caller; only its tests call it."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.caps :as caps]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-model :as model]))

(defn- thrown-msg [f] (try (f) nil (catch Exception e (ex-message e))))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(defn- rec-ents [nm leaves deps extra]
  (let [d (str "records/" nm)]
    {(str d "/record") (str "vs-record 1\nname " nm "\n"
                            (str/join (map-indexed (fn [i l] (str "leaf fn " i " \"" l "\"\n")) leaves))
                            extra)
     (str d "/deps") (str (str/join "\n" deps) (if (seq deps) "\n" ""))}))

(defn- dep-jar
  "a dependency jar: its records and a caps.edn claiming `claimed` for the :vs leg"
  [ents claimed]
  (jar/zip-store (map (fn [[n b]] {:name n :bytes b})
                      (assoc ents "META-INF/vs/caps.edn"
                             (jar/caps-bytes (jar/caps-manifest "//dep:dep.lib" "dep.lib" {:vs claimed}))))))

;; dep.lib/f calls dep.lib/g, which names System/getenv
(def honest-ents
  (merge (rec-ents "dep.lib/g" ["System/getenv"] ["System/getenv"]
                   "caps wasi:cli/environment\ncaps-direct wasi:cli/environment System/getenv\n")
         (rec-ents "dep.lib/f" ["dep.lib/g"] ["dep.lib/g"] "caps wasi:cli/environment\n")))

(def budget #{"wasi:cli/environment" "wasi:cli/stdout"})

(deftest an-honest-jar-is-accepted-and-its-reach-recomputed
  (let [r (caps/check-jar! (dep-jar honest-ents #{"wasi:cli/environment"}) budget)]
    (is (= #{"wasi:cli/environment"} (:caps r)))
    (is (= #{"wasi:cli/environment"} (get-in r [:reach "dep.lib/f"])))))

(deftest a-jar-whose-caps-edn-understates-is-refused
  (let [m (thrown-msg #(caps/check-jar! (dep-jar honest-ents #{}) budget))]
    (is (has-sub m "CAP REFUSED"))
    (is (has-sub m "caps.edn"))
    (is (has-sub m "wasi:cli/environment"))
    (is (has-sub m "dep.lib/f -> dep.lib/g -> System/getenv"))))

(deftest a-jar-whose-record-lines-lie-is-refused
  (testing "a record that names System/getenv but claims the empty row: the untrusted mode counts the leaf"
    (let [lie (merge honest-ents (rec-ents "dep.lib/g" ["System/getenv"] ["System/getenv"] "caps\n")
                     (rec-ents "dep.lib/f" ["dep.lib/g"] ["dep.lib/g"] "caps\n"))
          m (thrown-msg #(caps/check-jar! (dep-jar lie #{}) budget))]
      (is (has-sub m "CAP REFUSED: record dep.lib/g claims caps #{}"))
      (is (has-sub m "wasi:cli/environment"))))
  (testing "a record with no caps line is refused, never read as pure"
    (let [old (merge honest-ents (rec-ents "dep.lib/f" ["dep.lib/g"] ["dep.lib/g"] ""))]
      (is (has-sub (thrown-msg #(caps/check-jar! (dep-jar old #{"wasi:cli/environment"}) budget))
                   "dep.lib/f has no caps line")))))

(deftest a-dependency-over-the-consumer-budget-is-refused
  (let [m (thrown-msg #(caps/check-jar! (dep-jar honest-ents #{"wasi:cli/environment"}) #{"wasi:cli/stdout"}))]
    (is (has-sub m "CAP REFUSED"))
    (is (has-sub m "outside the consumer's budget"))
    (is (has-sub m "wasi:cli/environment"))))

(deftest a-checked-leaf-is-the-jars-leaf-and-a-lying-jar-is-never-a-leaf
  (testing "an honest jar: the leaf is jar-leaf's, with the recomputed reach beside it"
    (let [j (dep-jar honest-ents #{"wasi:cli/environment"})
          leaf (caps/jar-leaf-checked j budget)
          plain (model/jar-leaf {:label (:label leaf) :caps (:caps (jar/jar-caps j)) :sha256 (jar/jar-digest j)
                                 :cap-verdict (:cap-verdict leaf)})]
      (is (= (dissoc leaf :reach) plain))
      (is (= #{"wasi:cli/environment"} (:reach leaf)))))
  (testing "a jar whose caps.edn understates is refused before jar-leaf sees it; jar-leaf alone still believes it"
    (let [j (dep-jar honest-ents #{"wasi:cli/stdout"})]
      (is (some? (model/jar-leaf {:label "//dep:dep.lib" :caps (:caps (jar/jar-caps j)) :sha256 (jar/jar-digest j)
                                  :cap-verdict {:ok true}})))
      (is (has-sub (thrown-msg #(caps/jar-leaf-checked j budget)) "CAP REFUSED"))))
  (testing "a jar over the consumer's budget is refused"
    (is (has-sub (thrown-msg #(caps/jar-leaf-checked (dep-jar honest-ents #{"wasi:cli/environment"}) #{}))
                 "outside the consumer's budget"))))
