;; lever P2 — protocol calls: the call-site cache (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P2; PLAN P1 M5c).
;; Commit: caf78897e81 (kernel program_runtime + vars + thread_word, corpus macros.vs). What it changes: a protocol
;; method's body was (rt-ptab-call<k> P--vs-t-<m> this ...) — the method table's var read through prog:lookup-value (an
;; identity-cache probe, the Var's atom under a pin, a keep), then $ptab_find under a second pin. Now macros.vs
;; expand-defprotocol-leg emits (vs.core/rt-ptc-call<k> "<ns>/<P>--vs-t-<m>" this ...) for a fixed arity of 1-3 params,
;; and ((vs.core/rt-ptc-fn "<ns>/<P>--vs-t-<m>" this) this ...) for a method of several arities: a per-thread table of
;; 512 entries on (name leaf, receiver's type word) answers the impl with one word compare of the Var's root and one of
;; the table atom's value — no lookup, no pin, no keep — for a receiver with a type word (struct deftype, record, nil).
;; Scoreboard rows (prim_rows.clj, verbatim): protocol-mono, protocol-bi — a 2-param method (rt-ptc-call2) on deftypes;
;; protocol-bi alternates two types, both cached (the key includes the type word). Expected: faster by about the 18-19 %
;; §4.2 calls dispatch proper; the boxing and scope (T1, T2) stay.
;; Micro rows (each a different arm of the commit):
;;   p2-call1        a 1-param method (pk [this]) — rt-ptc-call1, the call with no other argument, so dispatch is most of
;;                   the row. Expected: faster.
;;   p2-record-recv  the 2-param method on a defrecord receiver — the record's type word keys the cache (a record is the
;;                   other type-worded receiver). Expected: faster.
;;   p2-multi-arity  a method with two arities (qm [this a] [this a b]) — the rt-ptc-fn arm: the cached impl fetched, then
;;                   applied. Expected: faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p2.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p2.clj -e '(perfc.lever-p2/-main "100000")'
(ns perfc.lever-p2)

(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(deftype T2 [k] P (pm [_ x] (- x k)))
(defprotocol Q (pk [this]) (qm [this a] [this a b]))
(deftype T3 [k] Q (pk [_] k) (qm [_ a] (+ a k)) (qm [_ a b] (+ a b k)))
(defrecord RP [k] P (pm [_ x] (+ x k)))

(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn protocol-bi [n] (let [a (T1. 3) b (T2. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm (if (even? i) a b) i))) acc))))

(defn p2-call1 [n t] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pk t))) acc)))
(defn p2-record-recv [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm r i))) acc)))
(defn p2-multi-arity [n t] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (qm t i))) acc)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row* [tag nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println tag nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn row [nm n g] (row* "ROW" nm n g))

(defn -main [& args]
  (let [n (parse-long (first args))   ;; NOT Long/parseLong (prim_rows.clj)
        t3 (T3. (+ 3 (rem n 1)))      ;; the Q receiver, made at run time: k = 3
        rp (RP. (+ 3 (rem n 1)))]     ;; the record receiver, made at run time: k = 3
    (row "protocol-mono" n #(protocol-mono n))
    (row "protocol-bi" n #(protocol-bi n))
    (row "p2-call1" n #(p2-call1 n t3))
    (row "p2-record-recv" n #(p2-record-recv n rp))
    (row "p2-multi-arity" n #(p2-multi-arity n t3))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
