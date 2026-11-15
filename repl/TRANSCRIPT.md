# vs-repl transcript

Recorded by `python3 vs/repl/test/pty_repl_test.py --transcript` (2026-10-03 ET): vs/repl/vs-repl over the engine
(vs/repl/repl.vs) on a real pty, 30 x 90, through the terminal layer's VT100 screen model. Each block is the
screen after the step; the timings in it are this run's.

**start**

```
user=>
```

**a defn with a docstring**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=>
```

**call it**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=>
```

***1 and *2 (a var is a value)**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=>
```

**doc**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=> (doc sq)
-------------------------
user/sq
([n])
  Square.
nil
user=>
```

**an exception is printed; the session keeps going**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=> (doc sq)
-------------------------
user/sq
([n])
  Square.
nil
user=> (throw (ex-info "boom" {:a 1}))
Execution error: boom
{:a 1}
user=>
```

**a runaway loop, then C-c: the engine is killed and the session rebuilt from its journal**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=> (doc sq)
-------------------------
user/sq
([n])
  Square.
nil
user=> (throw (ex-info "boom" {:a 1}))
Execution error: boom
{:a 1}
user=> (loop [i 0] (recur (inc i)))
```

**(C-c)**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=> (doc sq)
-------------------------
user/sq
([n])
  Square.
nil
user=> (throw (ex-info "boom" {:a 1}))
Execution error: boom
{:a 1}
user=> (loop [i 0] (recur (inc i)))

;; interrupted — rebuilding the session
;; session rebuilt (5 inputs replayed, 197 ms)
user=>
```

**the session survived**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=> (doc sq)
-------------------------
user/sq
([n])
  Square.
nil
user=> (throw (ex-info "boom" {:a 1}))
Execution error: boom
{:a 1}
user=> (loop [i 0] (recur (inc i)))

;; interrupted — rebuilding the session
;; session rebuilt (5 inputs replayed, 197 ms)
user=> (sq 7)
49
user=>
```

**a def, then Tab completes it from the session's vars**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=> (doc sq)
-------------------------
user/sq
([n])
  Square.
nil
user=> (throw (ex-info "boom" {:a 1}))
Execution error: boom
{:a 1}
user=> (loop [i 0] (recur (inc i)))

;; interrupted — rebuilding the session
;; session rebuilt (5 inputs replayed, 197 ms)
user=> (sq 7)
49
user=> (def my-total 42)
#'user/my-total
user=> (inc my-total
```

**Enter**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=> (doc sq)
-------------------------
user/sq
([n])
  Square.
nil
user=> (throw (ex-info "boom" {:a 1}))
Execution error: boom
{:a 1}
user=> (loop [i 0] (recur (inc i)))

;; interrupted — rebuilding the session
;; session rebuilt (5 inputs replayed, 197 ms)
user=> (sq 7)
49
user=> (def my-total 42)
#'user/my-total
user=> (inc my-total)
43
user=>
```

**C-d**

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=> (doc sq)
-------------------------
user/sq
([n])
  Square.
nil
user=> (throw (ex-info "boom" {:a 1}))
Execution error: boom
{:a 1}
user=> (loop [i 0] (recur (inc i)))

;; interrupted — rebuilding the session
;; session rebuilt (5 inputs replayed, 197 ms)
user=> (sq 7)
49
user=> (def my-total 42)
#'user/my-total
user=> (inc my-total)
43
user=>
```

exit code: 0
