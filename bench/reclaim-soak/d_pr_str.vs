;; d_pr_str — printing: pr-str of a nested value per call
(ns d-pr-str (:require [soak-lib :as s]))
(def W 20)
(def v {:a [1 2 3] :b {:c "str" :d #{1 2}} :e '(x y)})
(defn round [r] (dotimes [i W] (count (pr-str (assoc v :i i :r r)))))
(s/soak "d_pr_str" 200 20 round)
