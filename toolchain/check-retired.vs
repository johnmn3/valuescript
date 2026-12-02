(ns vs.tool.check-retired
  "check-retired — a retired surface stays retired (vs/.vs-retired-surfaces; CLAUDE.md rule 13; the landing lane's
   cutover, 2026-11-27: \"once you get all VS build flows working through the new tools … you'll delete the old tools\").

     vs run toolchain/check-retired.vs [<tree>]     <tree> defaults to `.`, the working directory (the vs/ tree)

   Each row of <tree>/.vs-retired-surfaces that is not blank and not a `#` comment names a path (its first field,
   relative to <tree>) and, after it, the change that retired it and what serves it now. A row whose path exists again
   in the tree is a resurrection: it is printed as `RETIRED-SURFACE: <path> is back (<why it was retired>)` and the check
   exits 1. Otherwise it prints `CHECK-RETIRED: <n> surfaces · 0 back -> OK` and exits 0. It reads the list and the
   tree; it writes nothing."
  {:vs/lang true}
  (:require [vs.toolchain.mintplan :as mp]
            [vs.file :as file]))

(defn- ws? [c] (or (= c 32) (= c 9) (= c 13)))

(defn- lines [t]
  (let [n (count t)]
    (loop [p 0 out []]
      (if (>= p n)
        out
        (let [e (let [i (mp/index-of t "\n" p)] (if (< i 0) n i))]
          (recur (inc e) (conj out (subs t p e))))))))

(defn- trim [t]
  (let [e (loop [e (count t)] (if (and (> e 0) (ws? (.charCodeAt t (dec e)))) (recur (dec e)) e))
        a (loop [a 0] (if (and (< a e) (ws? (.charCodeAt t a))) (recur (inc a)) a))]
    (subs t a e)))

(defn- row
  "a list line -> [path reason] (reason \"\" when the line has none), or nil for a blank or comment line"
  [l]
  (let [t (trim l)]
    (when (and (> (count t) 0) (not= (.charCodeAt t 0) 35))
      (let [i (loop [i 0] (if (and (< i (count t)) (not (ws? (.charCodeAt t i)))) (recur (inc i)) i))]
        [(subs t 0 i) (trim (subs t i))]))))

(defn- check [args]
  ;; the default tree is the working directory as the program reads it, `.` — `vs run` roots a program's paths at the
  ;; working directory, so $PWD (an absolute host path) named a directory under it. MEASURED (2026-12-01, the native front):
  ;; the pre-commit hook's `(cd $TOP && bin/vs run toolchain/check-retired.vs)` read `no list at /home/user/…` and exited 2
  (let [tree (or (first args) ".")
        list (str tree "/.vs-retired-surfaces")
        _ (when (not (mp/exists? list))
            (println (str "CHECK-RETIRED: no list at " list)) (System/exit 2))
        rows (vec (keep row (lines (file/read-file list))))
        back (filter (fn [[p _]] (mp/exists? (str tree "/" p))) rows)]
    (doseq [[p why] back] (println (str "RETIRED-SURFACE: " p " is back (" why ")")))
    (println (str "CHECK-RETIRED: " (count rows) " surfaces · " (count back) " back"
                  (if (seq back) " -> FAILED" " -> OK")))
    (System/exit (if (seq back) 1 0))))

(check (vec *command-line-args*))
