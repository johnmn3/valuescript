(ns em4.record
  "EM4 C5: the kernel's traces. *command-line-args*: none — the suite's rows, one `ROW <kind> <n> <domain> <seed>` a
   line; <kind> <n> <domain> <seed> — that row run through VS's own collections (the kernel's), one EDN line
   {:kind :n :domain :seed :trace [digest ...]}. One row a process: a compiled program frees only what an atom's write
   replaces, so a row's garbage must not reach the next (L22's discipline). record.sh compiles this with
   VS_CLJ_ROOTS=differential/src (no eve on the roots: the kernel program carries none of eve) and collects the lines
   in fixtures/kernel-traces.edn — CORRECTNESS.md §1's recorded traces, before the flip."
  (:require [em4.differential :as d]))

(let [[k n dom seed] *command-line-args*]
  (if (nil? k)
    (doseq [[kind n domain seeds] d/suite
            seed seeds]
      (println "ROW" (name kind) n domain seed))
    (let [kind (keyword k) n (parse-long n) dom (parse-long dom) seed (parse-long seed)]
      (prn {:kind kind :n n :domain dom :seed seed :trace (d/trace (d/impl-host) seed kind n dom)}))))
