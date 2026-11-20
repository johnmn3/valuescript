;; probe_loopcall.vs — LOOPCALL DIAGNOSIS §4's decisive measurement, cut for pair 7.
;; Four defns identical but for ONE per-row form, over the same 500k-row text, one thread
;; (run under the mesh at 1 worker):
;;   A (control)  acc + first-byte            — the byte loop as fermi wrote it
;;   B            acc + (- first-byte)        — pair 6: the kernel row (550-713 ms expected)
;;                                              pair 7 with the fix: ~= A
;;   C            acc + (- 0 first-byte)      — binary spelling, rung-served on every pair: ~= A
;;   D            acc + (unchecked-negate first-byte)
;;                                            — num-uneg has NO rung op: ~= B on every pair
;;                                              (if D ~= C instead, the rung-table diagnosis dies)
;; The byte loop is fermi's own idiom (vanilla_target.vs): leaf from slurp, base =
;; rt-addr + 24, bytes by mmap/u8. Answers must read b = c, b = d, a = -b (LC CHECK line; C is acc + (0 - fb), B's sum).
;; Arm E is compile-time only: the driver also compiles this file with VS_RUNG=why and
;; greps the build log for the rung verdict on these frames.
(ns loopcall-probe)

(def file (first (filter #(not= "--" %) *command-line-args*)))
(def text (slurp file))
(def nb (vs.core/rt-text-bytes text))

(defn lc-a [leaf nb]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))]
    (loop [q 0 fb -1 acc 0]
      (if (< q nb)
        (let [b (mmap/u8 (+ base q))]
          (if (= b 10)
            (recur (inc q) -1 (+ acc fb))
            (recur (inc q) (if (= fb -1) b fb) acc)))
        acc))))

(defn lc-b [leaf nb]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))]
    (loop [q 0 fb -1 acc 0]
      (if (< q nb)
        (let [b (mmap/u8 (+ base q))]
          (if (= b 10)
            (recur (inc q) -1 (+ acc (- fb)))
            (recur (inc q) (if (= fb -1) b fb) acc)))
        acc))))

(defn lc-c [leaf nb]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))]
    (loop [q 0 fb -1 acc 0]
      (if (< q nb)
        (let [b (mmap/u8 (+ base q))]
          (if (= b 10)
            (recur (inc q) -1 (+ acc (- 0 fb)))
            (recur (inc q) (if (= fb -1) b fb) acc)))
        acc))))

(defn lc-d [leaf nb]
  (let [base (long (+ (vs.core/rt-addr leaf) 24))]
    (loop [q 0 fb -1 acc 0]
      (if (< q nb)
        (let [b (mmap/u8 (+ base q))]
          (if (= b 10)
            (recur (inc q) -1 (+ acc (unchecked-negate fb)))
            (recur (inc q) (if (= fb -1) b fb) acc)))
        acc))))

(defn lc-time [f]
  (loop [i 0 best -1 ans 0]
    (if (< i 3)
      (let [t0 (System/nanoTime)
            a (f text nb)
            ms (quot (- (System/nanoTime) t0) 1000000)]
        (recur (inc i) (if (or (= best -1) (< ms best)) ms best) a))
      [best ans])))

(let [[msa aa] (lc-time lc-a)
      [msb ab] (lc-time lc-b)
      [msc ac] (lc-time lc-c)
      [msd ad] (lc-time lc-d)]
  (println "LC A ms=" msa "ans=" aa)
  (println "LC B ms=" msb "ans=" ab)
  (println "LC C ms=" msc "ans=" ac)
  (println "LC D ms=" msd "ans=" ad)
  (println "LC CHECK b==c" (= ab ac) "b==d" (= ab ad) "a==-b" (= aa (- ab))))
