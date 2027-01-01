;; D59 closing probe, load arm -- written 2026-11-10 by tatwd/d59-design.
;; Shape: the register's own D59 repro (MASTER-PLAN row D59: tally ovf
;; 1-66 per 5M/4w run) driven as a program: W workers churn drops on one
;; shared atom while each also runs private drop storms (a wide vector of
;; fresh maps built and let go per cycle), so enqueues contend for the
;; one queue lock under load and the queue is pressured toward
;; TALLY_ZQ_CAP between tosses.
;;
;; The tally audit is read by the runner at exit, as in the banked d57
;; A/B receipts: ovf / unheld / freed are reported per run by the harness,
;; not by the program.
;;
;; PASS (post-fix, all runs): ovf = 0 in every run; unheld = 0; the final
;; audit's freed count accounts for every storm block (no count-0 block
;; left QUEUED or PENDED at exit -- the rig asserts the exit state:
;; queue count 0, pending head 0, every worker's PEND chain 0 after its
;; release splice has been drained by the main thread's final flush).
;; FAIL (pre-fix, expected): ovf > 0 on the contended runs (the register
;; measured 1-66 per 5M/4w run) -- each one a block leaked for the run.
;;
;; DISCRIMINATION CAVEAT (the P1 rule): this load arm's pre-fix failure
;; rate is the register's measurement, not this lane's -- no build ran
;; here. The build must show this probe failing on the pre-fix tally
;; (ovf > 0) before it gates on the post-fix pass. The deterministic
;; arm (force the queue to TALLY_ZQ_CAP inside one unit at the
;; kernel-direct level, then flush and audit) is specified in
;; ../REPORT.md S5; together they are the acceptance the brief names:
;; a zero-queue overflow forced under load, leak count zero.
(ns d59-pend-probe
  "D59: contended drop storms against one shared atom (the ovf discriminator)."
  (:require [vs.thread :refer [thread-future thread-join]]))

(def args (filter #(not= "--" %) *command-line-args*))
(def n (if (first args) (parse-long (first args)) 20000))
(def w (if (second args) (parse-long (second args)) 4))
(def ua (atom {:n 0}))

(defn churn [k i] (count (str "x" i "-" k "-" (str i i))))

(defn storm [k]
  ;; one wide counted tree, built and let go whole: its root's drop
  ;; cascades thousands of zero-drops inside one flush's children walk
  (let [v (mapv (fn [i] {:k i :s (str "s" i)}) (range 4096))]
    (count v)))

(defn work [k]
  (loop [i 0 c 0]
    (if (< i n)
      (do (swap! ua (fn [m] {:n (:n m)}))
          (when (zero? (mod i 97)) (storm k))
          (recur (+ i 1) (+ c (churn k i))))
      c)))

(let [fs (mapv (fn [k] (thread-future (fn [] (work k)))) (range w))
      cs (mapv thread-join fs)
      ok (= @ua {:n 0})]
  (println "RESULT" "d59-pend" "ok=" ok "churn=" (reduce + 0 cs))
  (when-not ok (System/exit 1)))   ; a lost or torn swap: `vs test` reads the exit code
