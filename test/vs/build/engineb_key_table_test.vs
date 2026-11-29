(ns engineb-key-table-test
  "Wave 3, engine B's side of the three-way key-equality proof: export engine B's action-key table for
   test-fixtures/build/mini from a REPL source-build (vs.toolchain.repl-build export-key-table), in the
   harness/generator format ({:source :engine-b :keys {label key} :rows ({:label :key :inputs} sorted by
   label)}), and assert regeneration is byte-identical. A second identical REPL build is all :hit (tier 2)
   with the same keys. New namespace: no records (D11 / W0-B)."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.repl-build :as rb]
            [vs.toolchain.build-cas :as cas]))

(def table-path "/test/vs/build/ENGINE-B-key-table.edn")
(def root "/.vs-src-test/w3-engineb-keys")
(def proj (str root "/mini"))

(defn- rm-rf!
  "remove file or directory p, recursively; missing is fine"
  [p]
  (let [r (wasi/path-filestat p)]
    (cond (number? r) nil
          (= 3 (.charCodeAt r 16)) (do (doseq [n (or (cas/list-dir p) [])] (rm-rf! (str p "/" n)))
                                       (wasi/path-remove-directory p))
          :else (wasi/path-unlink-file p))))

(defn- copy-fixture!
  "a scratch copy of the miniature's VS sources, so the test never touches the tree"
  []
  (rm-rf! root)
  (cas/mkdirs! (str proj "/src/mini"))
  (doseq [f ["core.cljc" "app.vs" "unused.vs"]]
    (spit (str proj "/src/mini/" f) (slurp (str "/test-fixtures/build/mini/src/mini/" f)))))

(defn- read-text
  "the file at p as a string, or nil if it is missing"
  [p]
  (let [r (wasi/path-read p)]
    (if (number? r) nil r)))

(deftest engineb-miniature-key-table
  (copy-fixture!)
  (let [cas1 (str root "/cas1")
        exported (rb/export-key-table proj {:cas cas1})
        table (:table exported)
        text (:text exported)
        expected (read-text table-path)
        rows (:rows table)
        labels (mapv :label rows)]
    (testing "the table has one sorted row per VS unit, each with label, action key, and inputs digest"
      (is (= 3 (count rows)))
      (is (= ["//src/mini:mini.app" "//src/mini:mini.core" "//src/mini:mini.unused"] labels))
      (is (every? (fn [r]
                    (and (string? (:label r))
                         (string? (:key r))
                         (= 64 (count (:key r)))
                         (vector? (:inputs r))
                         (seq (:inputs r))
                         (every? (fn [d] (and (string? d) (= 64 (count d)))) (:inputs r))))
                  rows))
      (is (= (into {} (map (fn [r] [(:label r) (:key r)]) rows)) (:keys table)))
      (is (= :engine-b (:source table)))
      (is (= text (rb/key-table-text (rb/key-table)))))
    (testing "regeneration is byte-identical to the checked-in artifact"
      (is (some? expected))
      (is (= expected text)))
    (testing "these are the real-fixture keys (Coordinator 12:20 ET), not the Wave-2 synthetic core-1/app-1 keys"
      (is (= "685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379"
             (get (:keys table) "//src/mini:mini.core")))
      (is (= "4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970"
             (get (:keys table) "//src/mini:mini.app")))
      (is (= "afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b"
             (get (:keys table) "//src/mini:mini.unused")))
      (let [ks (set (vals (:keys table)))]
        (is (not (contains? ks "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb")))
        (is (not (contains? ks "82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0"))))
      (is (not (some (fn [d] (or (= d "core-1") (= d "app-1") (= d "core-0") (= d "app-0")))
                     (mapcat :inputs rows)))))
    (testing "run 1 builds every unit once, and the (shortened) action keys match the table"
      (let [by-short (into {} (map (fn [r] [(subs (:key r) 0 12) (:key r)]) rows))
            b (rb/build!)]
        (is (= {:actions 3 :built 3 :hit 0 :t1 0 :t2 0 :t3 0} (:summary b)))
        (is (every? (fn [e] (contains? by-short (:key e))) (:actions b)))))
    (testing "a second REPL (fresh open! on the same CAS) is all tier-2 hits with the same keys"
      (rb/open! proj {:cas cas1})
      (is (= (:keys table) (:keys (rb/key-table))))
      (let [b (rb/build!)]
        (is (= {:actions 3 :built 0 :hit 3 :t1 0 :t2 3 :t3 0} (:summary b)))))
    (testing "a second export over a fresh CAS is byte-identical"
      (is (= text (:text (rb/export-key-table proj {:cas (str root "/cas-det")})))))
    (rm-rf! root)))
