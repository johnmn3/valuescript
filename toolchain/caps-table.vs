(ns vs.tool.caps-table
  "caps-table — the host-name table's committed block, held to the kernel ports (type-system unit 4, step 1;
   docs/type-system/U4-capabilities.md §2.2). Run from the tree's root with `vs run`, which preopens the working
   directory at `/` (scripts/vs-wasm-leg, RUN CONTRACT); every path below is the tree's own:

     bin/vs run toolchain/caps-table.vs check
                    derive the kernel's labels from src/vs/kernel/wasm/{program_runtime,boot}.vs and compare them,
                    and every declared list, with vs.toolchain.caps as this program was compiled from it; prints
                    CAPS-TABLE: OK, or each problem and exits 1 (test/vs/u4_labels_test.vs holds the same)
     bin/vs run toolchain/caps-table.vs write
                    rewrite the block between `;; BEGIN KERNEL-TABLE` and `;; END KERNEL-TABLE` of
                    src/vs/toolchain/caps.vs with the derivation's result (written only when it differs), then
                    print what `check` would still report: a problem the block cannot fix (a declared list gone
                    stale, a new host-prefixed export with no label) is an edit of caps.vs by hand, with its reason
     bin/vs run toolchain/caps-table.vs print
                    the derived block on stdout, nothing written

   A kernel port edit that moves a host row makes `check` and the test red; `write` is the regeneration. The
   derivation itself refuses (CAPS-TABLE FAIL: stale: …) when a declared entry no longer matches the port."
  ;; System is required by name: this file carries no {:vs/lang true}, and under `vs run` a bare System/exit then
  ;; raises "No such namespace: System" before its argument runs (MEASURED 2026-12-11; toolchain/recognize-wasm.vs
  ;; requires it the same way)
  (:require [System :as System]
            [clojure.string :as str]
            [vs.toolchain.caps :as caps]))

(def begin-mark ";; BEGIN KERNEL-TABLE")
(def end-mark ";; END KERNEL-TABLE")

(def table-file "src/vs/toolchain/caps.vs")

(defn- derive-tree []
  (caps/derive-kernel (slurp "src/vs/kernel/wasm/program_runtime.vs") (slurp "src/vs/kernel/wasm/boot.vs")))

(defn- report [problems]
  (if (empty? problems)
    (do (println "CAPS-TABLE: OK") 0)
    (do (doseq [p problems] (println (str "CAPS-TABLE: " p))) 1)))

(defn- block-problems
  "table-problems without the lines the block's rewrite answers (they compare the tables this program was compiled
   from, which `write` has just replaced on disk)"
  [d]
  (vec (remove (fn [p] (str/includes? p "regenerate the KERNEL-TABLE block")) (caps/table-problems d))))

(defn- write! []
  (let [src (slurp table-file)
        a (str/index-of src begin-mark)
        b (str/index-of src end-mark)]
    (when (or (nil? a) (nil? b) (< b a))
      (throw (ex-info (str table-file " has no " begin-mark " … " end-mark " block") {})))
    (let [d (derive-tree)
          body-at (inc (str/index-of src "\n" a))
          out (str (subs src 0 body-at) (caps/table-text d) (subs src b))]
      (if (= out src)
        (println "CAPS-TABLE: the block is current")
        (do (spit table-file out) (println (str "CAPS-TABLE: wrote " table-file))))
      (report (block-problems d)))))

(defn- run [a]
  (let [v (first a)]
    (cond (and (= v "check") (= 1 (count a))) (report (caps/table-problems (derive-tree)))
          (and (= v "write") (= 1 (count a))) (write!)
          (and (= v "print") (= 1 (count a))) (do (print (caps/table-text (derive-tree))) 0)
          :else (do (println "usage: caps-table check|write|print, from the tree's root (see the ns doc)") 2))))

(System/exit (try (run (vec *command-line-args*))
                  (catch Exception e (println (str "CAPS-TABLE FAIL: " (ex-message e))) 1)))
