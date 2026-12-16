;; num_rows — type-system unit N (docs/type-system/UN-one-number-system.md §2.7): what one of each NUMBER operation
;; costs, on VS and on JVM Clojure from ONE portable file, in prim_rows.clj's shape: each row is a tight loop of n
;; operations; it prints the median and the minimum of 5 timed runs (after 5 warm-ups) as ns an operation, and its
;; answer (both sides must agree). 17 `ROW` lines, after one `MODE` line naming the overflow mode the file was compiled
;; under (`wrap`, `throw`; `jvm` on the JVM), so a wrap run and a throw run of the same rows are told apart in one log.
;;   VS:   bin/vs bench --prog test/perf/scoreboard/num_rows.clj --ns perfc.num-rows
;;         bin/vs run test/perf/scoreboard/num_rows.clj 100000        (and with --long-overflow throw, once L1 lands)
;;   JVM:  clojure -M -i test/perf/scoreboard/num_rows.clj -e "(perfc.num-rows/-main \"100000\")"
;; The typed rows keep every operand in a loop local. The three `-boxed` rows read an operand from a vector built at run
;; time (`v`, 1000 longs past 2^32; `dv`, 1000 doubles), so the untyped path has its own number.
;; No row overflows a long under + - *: there the JVM throws and VS wraps (UN §2.1 D1), and the answers must agree. The
;; wrapping rows use unchecked-*, whose answers the JVM shares.
;; kondo's namespace-name-mismatch is suppressed here, with its reason: the scoreboard's row files share the `perfc.`
;; prefix (prim_rows.clj, lever_rows.clj; `vs bench --ns`), and un_rows_test.vs pins this file's path and this name. The
;; file is a program both runtimes load by path, not a namespace on a source root.
#_{:clj-kondo/ignore [:namespace-name-mismatch]}
(ns perfc.num-rows
    (:require [clojure.math]))   ;; the JVM loads clojure.math only when asked (add-exact's home)

;; The JVM has no vs.core: there the name is made to answer :jvm, so one file compiles on both. VS answers
;; "ValueScript" for java.vm.name (MEASURED 2026-12-11, pair 53e611a8919c290b) and never runs this arm.
(when-not (= "ValueScript" (System/getProperty "java.vm.name"))
          (intern (create-ns 'vs.core) 'long-overflow-mode (fn [] :jvm)))

(defn overflow-mode []
  ;; A pair from before unit N's landing L1 has no such name: there `resolve` answers nil and the call below is never
  ;; run (run, it is a RUN-TRIP that ends the program; a `try` does not catch it — MEASURED 2026-12-11). That pair's
  ;; one mode is the old checked +, which threw "integer overflow".
  ;; kondo's unresolved-namespace is suppressed on the call, with its reason: vs.core is ValueScript's core namespace,
  ;; which no file defines and nothing requires; on the JVM the form above interns the name.
      (if (resolve 'vs.core/long-overflow-mode)
          #_{:clj-kondo/ignore [:unresolved-namespace]}
          (name (vs.core/long-overflow-mode))
          "checked-pre-L1"))

(defn add-long [n] (loop [i 0 acc 4294967296] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn add-exact [n] (loop [i 0 acc 4294967296] (if (< i n) (recur (inc i) (clojure.math/add-exact acc i)) acc)))
(defn add-unchecked [n] (loop [i 0 acc 4294967296] (if (< i n) (recur (inc i) (unchecked-add acc i)) acc)))
(defn mul-long [n] (loop [i 0 acc 1] (if (< i n) (recur (inc i) (bit-and (* acc 1000003) 4294967295)) acc)))
(defn mul-unchecked [n] (loop [i 0 acc 1] (if (< i n) (recur (inc i) (unchecked-multiply acc 6364136223846793005)) acc)))
(defn quot-long [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (+ acc (quot 9000000000000 i))) acc)))
(defn rem-mod [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (+ acc (rem (- i) 7) (mod (- i) 7))) acc)))
(defn div-ratio [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (if (integer? (/ i 3)) (inc acc) acc)) acc)))
;; UN §2.7 wrote (unsigned-bit-shift-right acc 3): that step has period 32 (acc ↦ acc ^ acc>>>3 is the identity after
;; 32 trips), and at every n that is a multiple of 32 — the board's 100,000 and 1,000,000 — the answer is 0 (MEASURED on
;; the JVM, 2026-12-11), which checks nothing. Shifted by 1 the period is 64 and the answer at 100,000 is 589140992.
(defn bits-64 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-xor acc (bit-shift-left i 40) (unsigned-bit-shift-right acc 1))) acc)))
(defn eq-long [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (bit-and i 1023) 512) (inc acc) acc)) acc)))
(defn eqeq-mixed [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (== (bit-and i 1023) 512.0) (inc acc) acc)) acc)))
;; UN §2.7 wrote (* 0.5 (- x 0.25)): that step is x' ≈ 1.5x, ##Inf by trip 1,750, an answer that checks nothing. With
;; the operands of the subtraction swapped the step is x' ≈ 0.5x + 0.125, which settles near 0.25: the same four
;; operations (/ * - +) a trip, and an answer whose digits both sides must reproduce.
(defn dbl-math [n] (loop [i 0 x 1.0] (if (< i n) (recur (inc i) (+ (/ x 1.0000001) (* 0.5 (- 0.25 x)))) x)))
(defn long->double [n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (double i))) x)))
(defn double->long [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long (* i 0.75)))) acc)))
(defn add-boxed [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn dbl-boxed [n dv] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (* 0.5 (nth dv (rem i 1000))))) x)))
(defn eq-boxed [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth v (rem i 1000)) 4294967807) (inc acc) acc)) acc)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row [nm n g]
      (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
      (let [ts (loop [i 0 acc []]
                     (if (< i 5)
                         (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
                         acc))
            r (g)]
           (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn -main [& args]
      (let [n (parse-long (first args))   ;; NOT Long/parseLong (prim_rows.clj: on VS its answer takes (< i n) off the fast path)
            v (vec (map (fn [i] (+ i 4294967296)) (range 1000)))   ;; 1000 longs past 2^32, built at run time
            dv (vec (map (fn [i] (+ 0.5 i)) (range 1000)))]        ;; 1000 doubles, built at run time
           (println "MODE" (overflow-mode))
           (row "add-long" n #(add-long n))
           (row "add-exact" n #(add-exact n))
           (row "add-unchecked" n #(add-unchecked n))
           (row "mul-long" n #(mul-long n))
           (row "mul-unchecked" n #(mul-unchecked n))
           (row "quot-long" n #(quot-long n))
           (row "rem-mod" n #(rem-mod n))
           (row "div-ratio" n #(div-ratio n))
           (row "bits-64" n #(bits-64 n))
           (row "eq-long" n #(eq-long n))
           (row "eqeq-mixed" n #(eqeq-mixed n))
           (row "dbl-math" n #(dbl-math n))
           (row "long->double" n #(long->double n))
           (row "double->long" n #(double->long n))
           (row "add-boxed" n #(add-boxed n v))
           (row "dbl-boxed" n #(dbl-boxed n dv))
           (row "eq-boxed" n #(eq-boxed n v))
           (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
