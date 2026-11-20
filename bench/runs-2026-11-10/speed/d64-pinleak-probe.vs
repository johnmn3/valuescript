(ns pinleak)
(def args (filter #(not= "--" %) *command-line-args*))
(def mode (first args))
(defn cons-loop-us []
  (let [t0 (System/nanoTime)]
    (loop [i 0 acc nil] (if (< i 20000) (recur (+ i 1) (cons i acc)) (count acc)))
    (quot (- (System/nanoTime) t0) 1000)))
(def arr (array 1 2 3))
(defn op []
  (cond
    (= mode "none") nil
    (= mode "stmt-swap-known") (do (swap! nil conj 1) nil)
    (= mode "value-swap") (swap! nil inc)
    (= mode "add-watch") (add-watch nil :k (fn [k r o n] n))
    (= mode "set-validator") (set-validator! {} nil)
    (= mode "aget-nil") (aget arr nil)
    (= mode "nth-huge") (nth arr 1e10)))
(let [b1 (cons-loop-us) b2 (cons-loop-us)
      r (try (op) :no-throw (catch Throwable e (str "threw " (.getName (class e)))))
      a1 (cons-loop-us) a2 (cons-loop-us)]
  (println "MODE" mode "op:" r "before-us" (min b1 b2) "after-us" (min a1 a2)
           "ratio" (quot (* 100 (min a1 a2)) (max 1 (min b1 b2)))))
