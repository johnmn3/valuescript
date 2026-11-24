;; kostya-brainfuck — Track 2 port of vs/bench/kostya/brainfuck.js.
;; Variant: rules-faithful — the original interpreter's semantics
;; (op tree, int wrapping cells, loop while cell > 0, %255
;; checksum with TRUNCATED remainder — clojure.core/rem, not mod,
;; tape doubling on growth). See ../c/brainfuck.c.
;;
;; Run: clojure -M kostya_brainfuck.clj <file>

(ns kostya-brainfuck)

(defn parse-block [chars state]
      (loop [ops []]
            (if (>= @state (count chars))
                ops
                (let [ch (nth chars @state)]
                     (swap! state inc)
                     (case ch
                           \+ (recur (conj ops [:inc 1]))
                           \- (recur (conj ops [:inc -1]))
                           \> (recur (conj ops [:move 1]))
                           \< (recur (conj ops [:move -1]))
                           \. (recur (conj ops [:print]))
                           \[ (recur (conj ops [:loop (parse-block chars state)]))
                           \] ops
                           (recur ops))))))

(defn run-ops [ops cells pos out sums]
      (doseq [[kind v] ops]
             (case kind
                   :inc (aset @cells @pos
                              (unchecked-int (+ (aget @cells @pos) v)))
                   :move (let [np (+ @pos v)]
                              (reset! pos np)
                              (when (>= np (alength @cells))
                                    (let [bigger (int-array (* 2 (alength @cells)))]
                                         (System/arraycopy @cells 0 bigger 0 (alength @cells))
                                         (reset! cells bigger))))
                   :loop (while (pos? (aget @cells @pos))
                                (run-ops v cells pos out sums))
                   :print (let [n (aget @cells @pos)]
                               (.append out (char n))
                               (let [s1 (rem (+ (first @sums) n) 255)
                                     s2 (rem (+ (second @sums) s1) 255)]
                                    (reset! sums [s1 s2]))))))

(defn -main [& args]
      (let [text (slurp (first args))
            chars (vec text)
            program (parse-block chars (atom 0))
            cells (atom (int-array 4096))
            pos (atom 0)
            out (StringBuilder.)
            sums (atom [0 0])]
           (run-ops program cells pos out sums)
           (print (str out))
           (println "checksum" (bit-or (bit-shift-left (second @sums) 8) (first @sums)))))

(apply -main *command-line-args*)
