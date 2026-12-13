(ns vs.vsm.observe
  "vs.vsm.observe — one compiled call, observed in this process (docs/type-system/U6-vsm-model.md §2.6).

   (observe f args)   f: a fn value, or a fully qualified symbol naming one (its namespace linked into this program);
                      args: a vector of values
     → {:result {:ok value} | {:thrown \"<Class>\" :message \"…\"}
        :allocs [16 counts]   blocks allocated during the call, by vs.memstat class
        :frees  [16 counts]   blocks freed during it
        :c15    [grown shrunk] class 15's bytes
        :tally  {:holds n :drops n :freed n}}   THE TALLY's counters over the call

   The counts are the kernel's own (vs.memstat/lap!, vs.memstat/tally): a lap is taken before the call and one after
   it. What the harness itself allocates between the two laps is in the counts; vs.vsm.check measures it on a call that
   does nothing and takes it off. A lazy answer is realized inside the lap. The arguments are read before the first lap and
   passed as locals: an argument in flight is held by its call and released after it (jit_wasm.vs THE CALL-ARGUMENT
   HOLDS), the release keeps it in the frame's scope, and a scope's second distinct kept value promotes its keep to a
   class-5 block (tally.vs tl_keep_in_d) — the observer's block, not the call's (MEASURED 2026-12-12, probes 10-12: one
   class-5 block exactly when a non-permanent box argument and the answer, or two such arguments, were kept)."
  (:require [clojure.string :as str]
            [vs.memstat :as memstat]))

(defn short-class
  "a class name without its package: \"java.lang.ArithmeticException\" → \"ArithmeticException\""
  [c]
  (let [c (str c)
        i (str/last-index-of c ".")]
    (if (nil? i) c (subs c (inc i)))))

(defn- class-of [e]
  (let [t (:vs-type e)]
    (cond (some? t) (short-class t)
          (some? (ex-data e)) "ExceptionInfo"
          :else "Throwable")))

(defn- call
  "f on its n arguments, a0-a3 read by the caller before its first lap: locals, so the call holds no argument in flight"
  [f n a0 a1 a2 a3 args]
  (case n
    0 (f)
    1 (f a0)
    2 (f a0 a1)
    3 (f a0 a1 a2)
    4 (f a0 a1 a2 a3)
    (apply f args)))

(defn- fn-of
  "f, or the fn the definition f names. A compiled program holds only the namespaces it links (no eval, and
   requiring-resolve resolves what is linked), so the program that observes ns/name requires ns"
  [f]
  (if (symbol? f)
    (let [v (resolve f)]
      (when (nil? v)
        (throw (ex-info (str "vs.vsm.observe: " f " is not in this process: its program must require " (namespace f))
                        {:vsm/observe f})))
      (deref v))
    f))

(defn observe
  "one call of f on args, with what the kernel counted over it"
  [f args]
  (let [f (fn-of f)
        args (vec args)
        n (count args)
        a0 (when (> n 0) (nth args 0))
        a1 (when (> n 1) (nth args 1))
        a2 (when (> n 2) (nth args 2))
        a3 (when (> n 3) (nth args 3))
        _ (memstat/lap!)
        t0 (:counters (memstat/tally))
        _ (memstat/lap!)
        result (try (let [v (call f n a0 a1 a2 a3 args)]
                      (when (seq? v) (dorun v))
                      {:ok v})
                    (catch :default e {:thrown (class-of e) :message (ex-message e)}))
        lap (memstat/lap!)
        t1 (:counters (memstat/tally))]
    {:result result
     :allocs (subvec lap 0 16)
     :frees (subvec lap 16 32)
     :c15 [(nth lap 32) (nth lap 33)]
     :tally {:holds (- (nth t1 0) (nth t0 0))
             :drops (- (nth t1 1) (nth t0 1))
             :freed (- (nth t1 4) (nth t0 4))}}))
