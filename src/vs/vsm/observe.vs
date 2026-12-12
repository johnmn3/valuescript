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
   does nothing and takes it off. A lazy answer is realized inside the lap.

   The call runs inside a try, whose attempt log takes THE TALLY's first log chunk (a class-5 block) at the first block
   logged in it. So the try logs one block of its own before the call (warm): the chunk is then the harness's in every
   observation, the one vs.vsm.check takes off included, and never the call's."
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

(defn- call [f args]
  (case (count args)
    0 (f)
    1 (f (nth args 0))
    2 (f (nth args 0) (nth args 1))
    3 (f (nth args 0) (nth args 1) (nth args 2))
    4 (f (nth args 0) (nth args 1) (nth args 2) (nth args 3))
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

(defn- warm
  "a block logged in the observer's own try, before the call"
  [n]
  [n n])

(defn observe
  "one call of f on args, with what the kernel counted over it"
  [f args]
  (let [f (fn-of f)
        args (vec args)
        _ (memstat/lap!)
        t0 (:counters (memstat/tally))
        _ (memstat/lap!)
        result (try (let [w (warm (count args))
                          v (call f args)]
                      (when (seq? v) (dorun v))
                      (when (nil? w) (throw (ex-info "vs.vsm.observe: no warm block" {:vsm/observe :warm})))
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
