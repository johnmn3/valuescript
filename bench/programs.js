/**
 * bench/programs.js — Clojure source programs used by cross-runtime benchmarks.
 *
 * Each program is a string of Clojure code that all runtimes can evaluate.
 * Programs return a result that can be verified for correctness.
 *
 * Categories follow the standard Clojure benchmark patterns used by
 * Babashka, nbb, Planck, Jank, and similar implementations.
 */

// --- Startup / trivial eval ---

export const STARTUP = '(+ 1 2)';

// --- Fibonacci (recursive) ---
// Classic CPU-bound micro-benchmark. Tests function call overhead.
// fib(30) = 832040

export const FIB_DEF = `
(defn fib [n]
  (if (<= n 1)
    n
    (+ (fib (- n 1)) (fib (- n 2)))))
`;

export const FIB_20 = `${FIB_DEF}(fib 20)`;     // 6765
export const FIB_30 = `${FIB_DEF}(fib 30)`;     // 832040
export const FIB_35 = `${FIB_DEF}(fib 35)`;     // 9227465

// --- Fibonacci (loop/recur) ---
// Tests tail-call / loop performance.

export const FIB_LOOP = `
(defn fib-loop [n]
  (loop [a 0 b 1 i 0]
    (if (= i n)
      a
      (recur b (+ a b) (inc i)))))
(fib-loop 70)
`;

// --- HashMap operations ---
// Tests persistent map performance: assoc, get, dissoc, reduce.

export const HASHMAP_BUILD_1K = `
(loop [m {} i 0]
  (if (= i 1000)
    (count m)
    (recur (assoc m (str "key-" i) i) (inc i))))
`;

export const HASHMAP_BUILD_10K = `
(loop [m {} i 0]
  (if (= i 10000)
    (count m)
    (recur (assoc m (str "key-" i) i) (inc i))))
`;

export const HASHMAP_LOOKUP_1K = `
(let [m (loop [m {} i 0]
          (if (= i 1000)
            m
            (recur (assoc m (str "key-" i) i) (inc i))))]
  (loop [sum 0 i 0]
    (if (= i 1000)
      sum
      (recur (+ sum (get m (str "key-" i) 0)) (inc i)))))
`;

// --- Vector operations ---
// Tests persistent vector performance: conj, nth, reduce.

export const VEC_BUILD_10K = `
(loop [v [] i 0]
  (if (= i 10000)
    (count v)
    (recur (conj v i) (inc i))))
`;

export const VEC_NTH_10K = `
(let [v (vec (range 10000))]
  (loop [sum 0 i 0]
    (if (= i 10000)
      sum
      (recur (+ sum (nth v i)) (inc i)))))
`;

export const VEC_REDUCE_SUM = `
(reduce + 0 (range 10000))
`;

// --- Sequence operations ---
// Tests lazy seq pipeline performance.

export const SEQ_MAP_FILTER = `
(->> (range 10000)
     (map inc)
     (filter even?)
     (take 1000)
     (reduce + 0))
`;

export const SEQ_MAPCAT = `
(->> (range 100)
     (mapcat (fn [x] [x (* x x)]))
     (take 100)
     (reduce + 0))
`;

// --- String operations ---

export const STRING_INTERP = `
(loop [s "" i 0]
  (if (= i 1000)
    (count s)
    (recur (str s "x") (inc i))))
`;

// --- Atom operations ---
// Tests atom CAS performance.

export const ATOM_SWAP_1K = `
(let [a (atom 0)]
  (dotimes [_ 1000]
    (swap! a inc))
  @a)
`;

// --- Higher-order function composition ---

export const HOF_COMP = `
(let [f (comp inc inc inc inc inc)]
  (loop [sum 0 i 0]
    (if (= i 10000)
      sum
      (recur (+ sum (f i)) (inc i)))))
`;

// --- Ackermann (deeply recursive, tests stack) ---
// ack(3,6) = 509

export const ACKERMANN = `
(defn ack [m n]
  (cond
    (zero? m) (inc n)
    (zero? n) (ack (dec m) 1)
    :else (ack (dec m) (ack m (dec n)))))
(ack 3 6)
`;

// --- Sieve of Eratosthenes ---

export const SIEVE_1000 = `
(defn sieve [n]
  (loop [s (set (range 2 (inc n))) i 2]
    (if (> (* i i) n)
      (count s)
      (recur (reduce disj s (range (* i i) (inc n) i))
             (inc i)))))
(sieve 1000)
`;

// --- Sort ---

export const SORT_10K = `
(let [v (vec (repeatedly 10000 #(rand-int 100000)))]
  (count (sort v)))
`;

// --- Transducers ---

export const TRANSDUCE_PIPELINE = `
(transduce
  (comp (map inc)
        (filter even?)
        (take 5000))
  + 0
  (range 100000))
`;

// --- Let/binding overhead ---

export const LET_DEEP = `
(loop [sum 0 i 0]
  (if (= i 10000)
    sum
    (let [a i
          b (+ a 1)
          c (+ b 2)
          d (+ c 3)
          e (+ d 4)]
      (recur (+ sum e) (inc i)))))
`;

// --- Multi-arity / apply ---

export const APPLY_VARIADIC = `
(defn my-sum [& args]
  (reduce + 0 args))
(loop [total 0 i 0]
  (if (= i 1000)
    total
    (recur (+ total (apply my-sum (range 10))) (inc i))))
`;

// === Programs grouped by category for the bench runner ===

export const CATEGORIES = {
  startup: {
    'eval (+ 1 2)': STARTUP,
  },
  fibonacci: {
    'fib(20) recursive':   FIB_20,
    'fib(30) recursive':   FIB_30,
    'fib(70) loop/recur':  FIB_LOOP,
  },
  collections: {
    'hashmap build 1K':    HASHMAP_BUILD_1K,
    'hashmap build 10K':   HASHMAP_BUILD_10K,
    'hashmap lookup 1K':   HASHMAP_LOOKUP_1K,
    'vec build 10K':       VEC_BUILD_10K,
    'vec nth 10K':         VEC_NTH_10K,
    'vec reduce sum 10K':  VEC_REDUCE_SUM,
  },
  sequences: {
    'map+filter+take+reduce': SEQ_MAP_FILTER,
    'mapcat pipeline':        SEQ_MAPCAT,
  },
  atoms: {
    'atom swap! 1K':       ATOM_SWAP_1K,
  },
  compute: {
    'ackermann(3,6)':      ACKERMANN,
    'sieve 1000':          SIEVE_1000,
    'sort 10K':            SORT_10K,
    'let binding deep':    LET_DEEP,
    'HOF comp pipeline':   HOF_COMP,
  },
  transducers: {
    'transduce pipeline':  TRANSDUCE_PIPELINE,
  },
};
