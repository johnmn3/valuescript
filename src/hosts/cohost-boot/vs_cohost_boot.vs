;; cohost on the VS kernel: the host adapter and the policy compiled in; cohost.rewrite, cohost.shim and cohost.boot
;; loaded at run time by the REPL this program carries (VS_REPL_PATH names the vendored cohost root).
(ns ^:vs/repl cohost.vs-boot
  (:require [cohost.hosts.vs]
            [cohost.adapter :as host]
            [cohost.policy :as policy]
            [vs.reader :as rdr]
            ;; the classes core.clj calls: a program that spells a class has its file compiled in, and core.clj is read
            ;; at run time here
            [clojure.lang.RT] [clojure.lang.Util] [clojure.lang.ASeq] [clojure.lang.APersistentVector]
            [clojure.lang.APersistentMap] [clojure.lang.APersistentSet] [clojure.lang.Symbol] [clojure.lang.Keyword]
            [clojure.lang.Var] [clojure.lang.Murmur3] [clojure.lang.ExceptionInfo] [clojure.lang.LazySeq])
  ;; eve's serializer makes one as it loads, and the class comes with a program only when a text of its own names it
  (:import [java.util.concurrent ConcurrentHashMap]))
(println "VS-COHOST: host" (host/host-name) "core-ns" (host/core-ns-sym))

;; ── the bench's native side (src/hosts/cohost-boot/bench.repl): each workload compiled here, the same text bench.repl evals over
;; VS's core in the REPL and over the booted stock core ──
(defn now-ns [] (System/nanoTime))
(defn time-ms "mean ms of reps calls of f" [f reps]
  (let [t0 (now-ns)]
    (dotimes [_ reps] (f))
    (/ (double (- (now-ns) t0)) (* 1000000.0 reps))))
(defn geomean [xs] (Math/exp (/ (reduce + 0.0 (map (fn [x] (Math/log x)) xs)) (count xs))))
(defn b-sum [n] (reduce + 0 (range n)))
(defn b-seq [n] (count (filter even? (map inc (range n)))))
(defn b-map [n] (count (reduce (fn [m i] (assoc m i (* i i))) {} (range n))))
(defn b-fib [n] (if (< n 2) n (+ (b-fib (- n 1)) (b-fib (- n 2)))))
(defn b-str [n] (count (apply str (map str (range n)))))
(defn b-freq [n] (count (frequencies (map (fn [i] (mod (* i 7919) 1000)) (range n)))))
(defn b-loop [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
