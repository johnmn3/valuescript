(ns modc-test
  "The module translator's sources (src/engine/emit-c/modc-vs) against the engine that carries it. What the translator writes and
   refuses is aot/test/modc.c's to hold, and what its C and its code compute aot/test/run.c's: both start the engine's programs,
   which `vs test` serves no test (vs.host's :proc)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]))

;; ── one list of the interpreter's instructions, three places ──────────────────────────────────────────────────

(def ir-src (fs/read-text "src/engine/emit-c/modc-vs/ir.vs"))
(def isa
  (let [t (subs ir-src (str/index-of ir-src "(texts ISA"))]
    (mapv second (re-seq #"\"([A-Z0-9_]+)\"" (subs t 0 (str/index-of t ")"))))))

(deftest the-interpreters-instructions-are-numbered-once
  (is (= (count isa) (parse-long (second (re-find #"\(const ISA-COUNT (\d+)\)" ir-src)))))
  (testing "ir.vs's own numbers"
    (let [wrong (remove (fn [[_ nm n]] (= (str/replace nm "-" "_") (get isa (parse-long n))))
                        (re-seq #"\(const OP-([A-Z0-9-]+) (\d+)\)" ir-src))]
      (is (= [] (vec wrong)))))
  (testing "an instruction of ops.vs whose code is one of the interpreter's: the number is that name's"
    (let [ops (fs/read-text "src/engine/emit-c/modc-vs/ops.vs")
          rows (re-seq #"\[0x[0-9a-f]+ \"([A-Z0-9_]+)\" 0 \"[a-z:]+\" \\[a-z] 0 (?:\"[^\"]*\"|0) (\d+)\]" ops)]
      (is (< 100 (count rows)))
      (is (= [] (vec (remove (fn [[_ nm n]] (= nm (get isa (parse-long n)))) rows))))))
  (testing "vs-interp.c's own list, built from its macros, is compared with a module's as the module is loaded"
    (is (str/includes? (fs/read-text "src/engine/aot/vs-interp.c") "ir.vs's ISA exactly, in its order"))))
