;; repl_ops_intern.vs — stream 4 item 1: the runtime's name tables under a growing population, as a REPL boot grows them
;; (every form read and rewritten makes symbols and keywords; the codemod makes qualified ones): n distinct symbols, then
;; n distinct keywords, then n re-reads of them, then read-string of small forms, each in ns a pass, timed in blocks of
;; n/4 so a cost that grows with the table shows as a rising row. Compiled by CP11 and CP17, run alone.
(ns repl-ops-intern)

(def n (or (parse-long (or (first *command-line-args*) "")) 100000))
(def q (quot n 4))

(defn block [label f]
  (loop [b 0]
    (when (< b 4)
      (let [t0 (System/nanoTime)
            r (loop [i (* b q) acc 0] (if (< i (* (inc b) q)) (recur (inc i) (+ acc (f i))) acc))
            t1 (System/nanoTime)]
        (println label "block" b (quot (- t1 t0) q) "ns/pass" "->" r)
        (recur (inc b))))))

(block "symbol-new" (fn [i] (count (name (symbol "user" (str "s" i))))))
(block "keyword-new" (fn [i] (count (name (keyword "user" (str "k" i))))))
(block "symbol-again" (fn [i] (count (name (symbol "user" (str "s" i))))))
(block "read-string" (fn [i] (count (read-string (str "(defn f" i " [x] (+ x " i "))")))))
(block "gensym" (fn [i] (count (name (gensym "g")))))
