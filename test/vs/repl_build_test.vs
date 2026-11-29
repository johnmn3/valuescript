(ns repl-build-test
  "vs.toolchain.repl-build — engine B's build over the §4.2 miniature as the REPL drives it (open! plan build! action-log
   cache-status): a first build runs every VS unit once; an edit to mini.core plans and builds exactly mini.core and its
   dependent mini.app; an identical build in a fresh open! is all tier-2 hits; an empty tier 2 over a tier-3 stub is all
   tier-3 hits. The fixture is copied to a scratch root (gitignored /.vs-src-test/) so the edit never touches the tree."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.repl-build :as rb]
            [vs.toolchain.build-cas :as cas]))

(def root "/.vs-src-test/repl-build")
(def proj (str root "/mini"))

(defn- rm-rf! [p]
  (let [r (wasi/path-filestat p)]
    (cond (number? r) nil
          (= 3 (.charCodeAt r 16)) (do (doseq [n (or (cas/list-dir p) [])] (rm-rf! (str p "/" n)))
                                       (wasi/path-remove-directory p))
          :else (wasi/path-unlink-file p))))

(defn- copy-fixture! []
  (rm-rf! root)
  (cas/mkdirs! (str proj "/src/mini"))
  (doseq [f ["core.cljc" "app.vs" "unused.vs"]]
    (spit (str proj "/src/mini/" f) (slurp (str "/test-fixtures/build/mini/src/mini/" f)))))

(def edited "(ns mini.core\n  \"edited\")\n\n(defn stamp [] :mini.core/edited)\n")

(defn- labels [b] (mapv :label (:actions b)))
(defn- outcomes [b] (mapv :outcome (:actions b)))

(deftest repl-driven-build
  (copy-fixture!)
  (let [c1 (str root "/cas1") c2 (str root "/cas2")
        core "//src/mini:mini.core" app "//src/mini:mini.app" unused "//src/mini:mini.unused"]
    (testing "open! names the project's VS units by their build-gen labels"
      (is (= [app core unused] (:units (rb/open! proj {:cas c1})))))
    (testing "the first build runs every unit once, dependency first, all :built"
      (let [p (rb/plan) b (rb/build!)]
        (is (= p (labels b)))
        (is (= 3 (count p)))
        (is (= [core app] (filterv (fn [l] (contains? #{core app} l)) p)))
        (is (= [:built :built :built] (outcomes b)))))
    (testing "nothing changed: nothing planned"
      (is (= [] (rb/plan)))
      (is (= [] (:actions (rb/build!)))))
    (testing "an edit to mini.core plans and builds exactly mini.core and its dependent mini.app"
      (spit (str proj "/src/mini/core.cljc") edited)
      (is (= [core app] (rb/plan)))
      (let [b (rb/build!)]
        (is (= [core app] (labels b)))
        (is (= [:built :built] (outcomes b)))))
    (testing "the action log holds both builds; the CAS holds 5 results"
      (is (= 5 (count (rb/action-log))))
      (is (= {:tier1 5 :tier2 5 :log-lines 5} (select-keys (rb/cache-status) [:tier1 :tier2 :log-lines]))))
    (testing "an identical build in a fresh open! (a new REPL) is all tier-2 hits"
      (rb/open! proj {:cas c1})
      (let [b (rb/build!)]
        (is (= 3 (count (:actions b))))
        (is (= {:actions 3 :built 0 :hit 3 :t1 0 :t2 3 :t3 0} (:summary b)))))
    (testing "an empty tier 2 over tier 3 = the first CAS: all tier-3 hits"
      (rb/open! proj {:cas c2 :remote c1})
      (is (= {:actions 3 :built 0 :hit 3 :t1 0 :t2 0 :t3 3} (:summary (rb/build!)))))
    (testing "THE SESSION script through the toolchain-side hook: 7 built, then 7 tier-2 hits, then 7 tier-3 hits, same keys"
      (spit (str proj "/src/mini/core.cljc") (slurp "/test-fixtures/build/mini/src/mini/core.cljc"))
      (let [script [[:forms (str proj "/src/mini/core.cljc")] [:forms (str proj "/src/mini/app.vs")]
                    [:eval "(ns mini.core)"] [:eval "(defn stamp [] :mini.core/edited)"] [:eval "(ns mini.app)"] [:eval "(go)"]]
            ex (fn [op payload] [(str "R " (count payload))])
            s1 (str root "/s1") s3 (str root "/s3")
            r1 (rb/session-run! script {:cas s1 :project proj :exec ex})
            r2 (rb/session-run! script {:cas s1 :project proj :exec ex})
            r3 (rb/session-run! script {:cas s3 :remote s1 :project proj :exec ex})]
        (is (= 8 (:requests r1)))
        (is (= [core core app app core app app] (labels r1)))
        (is (= {:actions 7 :built 7 :hit 0 :diverged 0 :t1 0 :t2 0 :t3 0} (:summary r1)))
        (is (= {:actions 7 :built 0 :hit 7 :diverged 0 :t1 0 :t2 7 :t3 0} (:summary r2)))
        (is (= {:actions 7 :built 0 :hit 7 :diverged 0 :t1 0 :t2 0 :t3 7} (:summary r3)))
        (is (= ["R 4"] (:last-answer r1)))
        (is (= (:keys r1) (:keys r2) (:keys r3)))
        (is (= (mapv :key (:actions r1)) (mapv :key (:actions r3))))))
    (testing "a session answer that moved is :diverged, never a hit"
      (let [script [[:eval "(ns mini.core)"] [:eval "(defn stamp [] 1)"]]
            s4 (str root "/s4")]
        (rb/session-run! script {:cas s4 :project proj :exec (fn [_ p] ["R a"])})
        (is (= 2 (:diverged (:summary (rb/session-run! script {:cas s4 :project proj :exec (fn [_ p] ["R b"])})))))))
    (rm-rf! root)))
