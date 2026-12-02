(ns vs.bench.records-phases
  "phases <records-root> — the records check's pieces timed one at a time over a whole records tree, each by the wall
   clock: `PHASE <name> <n> <ms> <us/op>`. The pieces are vs.toolchain.records' public fns, run as check runs them:
   all-defs (list every namespace, read every record), read-record of each, record-digest of each, def-rel of each
   name, the built/ listing of each definition, unesc of each stamp. Compiled and run as the records tool is:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ phases.wasm <root>"
  {:vs/lang true}
  (:require [vs.toolchain.records :as r]))

(defn- now [] (System/currentTimeMillis))

(defn- report [nm n t0]
  (let [ms (- (now) t0)]
    (println (str "PHASE " nm " " n " " ms " ms " (if (> n 0) (/ (* 1000.0 ms) n) 0) " us/op"))))

(defn- run [root]
  (let [t (now) entries (r/all-defs root) n (count entries)]
    (report "all-defs" n t)
    (let [t (now) recs (mapv (fn [e] (r/read-record (nth e 2))) entries)]
      (report "read-record" n t)
      (let [t (now)] (doseq [e entries] (r/record-digest (nth e 2))) (report "record-digest" n t))
      (let [t (now)] (doseq [e entries] (r/sha (nth e 2))) (report "sha-record" n t))
      (let [t (now)] (doseq [x recs] (r/def-rel (:name x))) (report "def-rel" n t))
      (let [t (now)] (doseq [x recs] (r/esc (:name x))) (report "esc-name" n t))
      (let [t (now)] (doseq [e entries] (r/read-bytes (r/join-path (nth e 1) "record"))) (report "read-bytes-record" n t))
      (let [t (now)] (doseq [e entries] (r/join-path (nth e 1) "built")) (report "join-path" n t))
      (let [t (now) fs (mapv (fn [e] (r/list-dir (r/join-path (nth e 1) "built"))) entries)
            k (reduce + 0 (map count fs))]
        (report "list-dir-built" n t)
        (let [t (now)] (doseq [f fs] (doseq [x f] (r/unesc x))) (report "unesc-stamp" k t)))
      (let [t (now)] (doseq [x recs] (r/minter-of (:raw x))) (report "minter-of" n t))
      (let [t (now)] (doseq [e entries] (r/lines (nth e 2))) (report "lines-record" n t)))
    0))

(System/exit (run (first *command-line-args*)))
