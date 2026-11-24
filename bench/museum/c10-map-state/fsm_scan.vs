(ns museum.fsm-scan)
;; c10 small maps as state: a character state machine (case on the mode) over a generated string, counting words
;; and numbers and summing the numbers; state is a 4-key map.
;; args: <n>  (characters)

(defn gen-text [n]
  (apply str (map #(nth "ab 12c d34 5 e" (mod (* % 7919) 14)) (range n))))

(defn step [{:keys [mode words nums acc sum] :as s} ch]
  (let [digit (Character/isDigit ch) letter (Character/isLetter ch)]
    (case mode
      :space (cond digit (assoc s :mode :num :acc (- (int ch) 48))
                   letter (assoc s :mode :word :words (inc words))
                   :else s)
      :word (if (or digit letter) s (assoc s :mode :space))
      :num (if digit
             (assoc s :acc (+ (* 10 acc) (- (int ch) 48)))
             (assoc s :mode :space :nums (inc nums) :sum (+ sum acc))))))

(defn run [n]
  (let [s (reduce step {:mode :space :words 0 :nums 0 :acc 0 :sum 0} (gen-text n))]
    (select-keys s [:words :nums :sum])))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
