;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: p7 defn+loop+conj+str → `50 v49`.
;; expect: 50 v49
(ns p7)
(defn build [n] (loop [i 0 v []] (if (< i n) (recur (+ i 1) (conj v (str "v" i))) v)))
(let [v (build 50)] (println (count v) (peek v)))
