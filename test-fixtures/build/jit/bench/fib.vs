(ns fib-bench
  "JIT-vs-interpreter bench leg (W7-B PREP): naive recursive fib — call- and arithmetic-heavy, no host I/O
   beyond the one result line."
  {:vs/lang true})

(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))

(println (fib 27))
