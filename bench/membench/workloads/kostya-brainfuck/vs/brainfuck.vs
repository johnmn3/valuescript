;; kostya-brainfuck — Track 2 port of vs/bench/kostya/brainfuck.js.
;; Variant: rules-faithful — the original interpreter's semantics
;; (op tree, int wrapping cells, loop while cell > 0, %255
;; checksum with truncated remainder — rem, not mod; tape
;; doubling on growth). See ../c/brainfuck.c.
;;
;; Input vehicle: the program file path comes from argv (compiled
;; VS programs slurp files, not stdin).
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

(def cells (atom (int-array 4096)))
(def pos (atom 0))
(def out-chars (atom []))
(def sums (atom [0 0]))

(defn run-ops [ops]
  (doseq [op ops]
    (let [kind (first op) v (second op)]
      (case kind
        :inc (aset @cells @pos (+ (aget @cells @pos) v))
        :move (let [np (+ @pos v)]
                (reset! pos np)
                (when (>= np (alength @cells))
                  (let [bigger (int-array (* 2 (alength @cells)))]
                    (loop [i 0]
                      (when (< i (alength @cells))
                        (aset bigger i (aget @cells i))
                        (recur (inc i))))
                    (reset! cells bigger))))
        :loop (loop []
                (when (> (aget @cells @pos) 0)
                  (run-ops v)
                  (recur)))
        :print (let [n (aget @cells @pos)]
                 (reset! out-chars (conj @out-chars (char n)))
                 (let [s1 (rem (+ (first @sums) n) 255)
                       s2 (rem (+ (second @sums) s1) 255)]
                   (reset! sums [s1 s2])))))))

(def args (filter #(not= "--" %) *command-line-args*))
(def text (slurp (first args)))
(def program (parse-block (vec text) (atom 0)))
(run-ops program)
(print (apply str @out-chars))
(println "checksum" (bit-or (bit-shift-left (second @sums) 8) (first @sums)))
