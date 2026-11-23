;; VS micro-op suite — Clojure/JVM anchor (Track 3). Variant:
;; rules-faithful. The cross-language anchor subset of
;; ../PREDICTIONS.md: the same op loops, printing a result
;; checksum so the work cannot be optimized away. Bytes/op
;; measurement is the pilot's job via the Lane B adapters; this
;; program is the portable anchor source.
;;
;; Run: clojure -M micro_ops.clj [reps]

(ns micro-ops)

(defn -main [& args]
      (let [reps (if (seq args) (Long/parseLong (first args)) 200000)
            m11 {:id 1 :kind 2 :tag 3 :parent 6}]
           (loop [i 0 acc 0]
                 (if (< i reps)
                     (recur (inc i)
                            (-> acc
                                (+ (inc (rem i 100)))          ; small int add
                                (+ (+ i 100000))                ; large int add
                                (+ (long (* (+ i 1.5) 2)))      ; double add
                                (+ (count (str "a" i)))         ; short string
                                (+ (count (assoc m11 :parent i))))) ; small map assoc
                     (println "checksum" acc)))))

(apply -main *command-line-args*)
