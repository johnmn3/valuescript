;; d_regex — a regex compiled and matched per call (re-pattern, re-find, re-seq)
(ns d-regex (:require [soak-lib :as s]))
(def W 20)
(defn round [r]
  (dotimes [i W]
    (let [p (re-pattern (str "a(\\d+)b" (mod i 3)))
          s (str "xxa" r "b" (mod i 3) "yy a12b0")]
      (+ (count (re-seq #"\d+" s)) (count (or (re-find p s) ""))))))
(s/soak "d_regex" 200 20 round)
