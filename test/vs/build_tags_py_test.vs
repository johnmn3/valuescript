;; vs-test-timeout: 180
(ns build-tags-py-test
  "Python Layer-1 tagger (W4-B): vs.toolchain.build-tags-py over the checked-in
   stdlib table, the miniature pathlib+time module, and the subprocess finding
   fixture. New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.toolchain.build-tags-py :as tags]))

(def mini-path "test-fixtures/build/mini/py/mini_paths.py")
(def finding-path "test-fixtures/build/findings/subprocess_finding.py")

(def mini-caps
  "inferred :lpy set for mini_paths.py: pathlib (fs + streams) + time (both clocks,
   because `import time` takes the module default; time.time also names wall-clock)."
  #{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
    "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"})

(deftest table-names-only-registry-capabilities
  (testing "every :caps name in the checked-in table is a vs.cap/capabilities key"
    (let [t (tags/load-table)]
      (is (map? t))
      (is (every? (fn [n] (contains? cap/capabilities n))
                  (mapcat (fn [e] (or (:caps (val e)) #{})) (:modules t))))
      (is (every? (fn [n] (contains? cap/capabilities n))
                  (mapcat (fn [e] (or (:caps (val e)) #{})) (:calls t))))
      (is (contains? (:ungrantable t) "subprocess"))
      (is (= :process-spawn (:kind (get (:ungrantable t) "subprocess")))))))

(deftest miniature-pathlib-time-inferred-set
  (testing "mini_paths.py (pathlib + time) has the published inferred set and no findings"
    (let [r (tags/tag-file mini-path)]
      (is (= {:lpy mini-caps} (:caps r)))
      (is (= mini-caps (get-in r [:caps :lpy])))
      (is (every? (fn [n] (contains? cap/capabilities n)) (get-in r [:caps :lpy])))
      (is (= [] (:findings r)))
      (is (not (contains? (get-in r [:caps :lpy]) "subprocess"))))))

(deftest subprocess-is-a-finding-not-a-tag
  (testing "both directions: the finding is present AND no inferred cap derives from it"
    (let [r (tags/tag-file finding-path)
          fs (:findings r)
          spawn (filterv (fn [f] (and (= :process-spawn (:kind f))
                                      (= "subprocess" (:module f))))
                         fs)]
      (is (seq spawn) "finding present")
      (let [f (first spawn)]
        (is (= :build-tags-py/finding (:type f)))
        (is (= :process-spawn (:kind f)))
        (is (= "subprocess" (:module f)))
        (is (or (= "subprocess" (:call f)) (= "subprocess.run" (:call f))))
        (is (map? (:site f)))
        (is (string? (get-in f [:site :path])))
        (is (= finding-path (get-in f [:site :path])))
        (is (number? (get-in f [:site :line])))
        (is (>= (get-in f [:site :line]) 1)))
      (is (= #{} (get-in r [:caps :lpy])) "no tag minted from subprocess")
      (is (not (some (fn [n] (or (= n "subprocess") (contains? (str n) "spawn")))
                     (get-in r [:caps :lpy])))))))

(deftest pathlib-plus-subprocess-keeps-pathlib-caps
  (testing "a module that uses pathlib and subprocess keeps pathlib caps and reports the finding"
    (let [src (str "from pathlib import Path\n"
                   "import subprocess\n"
                   "def go(p):\n"
                   "    p.write_text('x')\n"
                   "    subprocess.run(['echo', 'x'])\n")
          r (tags/tag-source src {:path "combo.py"})
          fs (:findings r)
          spawn (filterv (fn [f] (= :process-spawn (:kind f))) fs)]
      (is (seq spawn))
      (is (= "subprocess" (:module (first spawn))))
      (is (contains? (get-in r [:caps :lpy]) "wasi:filesystem/types"))
      (is (not (some (fn [n] (= n "subprocess")) (get-in r [:caps :lpy]))))
      (is (= [] (filterv (fn [f] (= :table-gap (:kind f))) fs))))))

(deftest unknown-surface-is-a-table-gap
  (testing "a module the table does not know is a table-gap finding, not a silent empty tag"
    (let [r (tags/tag-source "import no_such_py_surface\n" {:path "gap.py"})
          gaps (filterv (fn [f] (= :table-gap (:kind f))) (:findings r))]
      (is (seq gaps))
      (is (= :build-tags-py/finding (:type (first gaps))))
      (is (= "no_such_py_surface" (:module (first gaps))))
      (is (= "no_such_py_surface" (:call (first gaps))))
      (is (= #{} (get-in r [:caps :lpy]))))))

(deftest known-pure-module-is-not-a-gap
  (testing "json is a known compute surface: empty caps, no table-gap"
    (let [r (tags/tag-source "import json\n" {:path "pure.py"})]
      (is (= #{} (get-in r [:caps :lpy])))
      (is (= [] (:findings r))))))
