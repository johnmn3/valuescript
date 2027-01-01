(ns session-low-regions-const
  "A CONSTANT STAYS A NUMBER when it is the address of a window's bytes that look like a string leaf, a boxed long or a boxed
   double. The link finds the string a constant names by the bytes at its address (boot.vs lk_leafp, lk_note), and a window
   lies below the data now (alloc.vs claim_low): no leaf lies below region 16 (LOW_END), so an address there is no string.
   One THE SESSION, whose compiler reads the memory the window lies in; a macro puts the window's address into the code.

     <compiled low_regions_const.wasm> <vs-embed> <dev image> <work dir>
                                       run under a host serving vs.host's proc family: vs-aot --host --inherit-env --dir /::/ …

   (The check stood in test/vs, written with `eval`: a program's eval evaluates and compiles nothing, so it linked nothing.)
   Prints `HOST-TEST: low-regions-const checks=N pass=P fail=F`; exit 0 only at F = 0 and N > 0."
  (:require [vs.host :as host]
            [clojure.string :as str]))

(defn- uses
  "a fn that spells the address off bytes into the window as a constant, in the places a constant may stand"
  [nm off]
  (str "(defn " nm " [] (let [x (at " off ")] [x (inc x) (int? x) (mmap/i32 (at " off ")) (str (at " off "))"
       " (loop [i 0 s 0] (if (< i 3) (recur (inc i) (+ s (at " off "))) s))]))"))
(defn- held [n nm off]
  [(str "(println \"CHK\" " n " (= (" nm ") (let [a (+ w " off ")] [a (inc a) true (mmap/i32 a) (str a) (* 3 a)])))") "true"])

(def requests
  [["(def w (mmap/reserve! 900000))"]
   ["(defmacro at [off] (+ w off))"]
   ;; the bytes of a string leaf, of a boxed long and of a boxed double
   ["(do (mmap/i32! (+ w 4096) 2610732338) (mmap/i32! (+ w 4112) 3) (mmap/i32! (+ w 4120) 6513249))"]
   ["(do (mmap/i32! (+ w 8192) -791621423) (mmap/i32! (+ w 8208) 77))"]
   ["(do (mmap/i32! (+ w 12288) -151587082) (mmap/f64! (+ w 12304) 2.5))"]
   ["(println \"CHK\" 1 (< 0 w 16842752))" "true"]   ;; else the window lies above, and the rest shows nothing
   [(uses "as-leaf" 4096)] [(uses "as-long" 8192)] [(uses "as-double" 12288)]
   (held 2 "as-leaf" 4096) (held 3 "as-long" 8192) (held 4 "as-double" 12288)])

(let [[embed img work] *command-line-args*
      req (fn [op id t] (str op " " id " " (count t) "\n" t))
      _ (host/proc-run ["mkdir" "-p" work] {:in :null})
      in (str (apply str (map-indexed (fn [i [t]] (req "eval" (inc i) t)) requests)) (req "quit" (inc (count requests)) ""))
      r (host/proc-run [embed "--exec-load" "abi" "--dir" (str work "::/") img "session" "exec" "lazy" "print" "x.vs"]
                       {:in :text :in-text in :out :capture :err :capture})
      got (into {} (keep (fn [l] (when-let [[_ n a] (re-matches #"CHK (\d+) (.*)" l)] [n a])) (str/split-lines (or (:out r) ""))))
      want (into {} (keep (fn [[t a]] (when a [(second (re-find #"\"CHK\" (\d+) " t)) a])) requests))
      bad (remove (fn [[k a]] (= a (get got k))) want)]
  (doseq [[k a] bad] (println (str "FAIL " k ": want " a ", got " (get got k "(no answer)"))))
  (when (seq bad) (println (:out r)) (println (:err r)))
  (println (str "HOST-TEST: low-regions-const checks=" (count want) " pass=" (- (count want) (count bad)) " fail=" (count bad)))
  (System/exit (if (and (pos? (count want)) (empty? bad)) 0 1)))
