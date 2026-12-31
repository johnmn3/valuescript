(ns cohost.core-rest
  "clojure.core's functions that cohost's emitted core leaves out and plain Clojure can write, served to user code by THE
   DEFAULT CORE (vs.main.compose core-language-refers) as vs.java-seqs' enumeration-seq is: a program that names one
   compiles this file in front of it."
  (:refer-clojure :exclude [iteration pmap]))

(defn iteration
  "clojure.core/iteration (core.clj, 1.11): a seqable and reducible of what `step`, called with initk and then with each
   key it answers, gives: vf the value of an answer, kf its next key (nil ends), somef whether there is one."
  [step & {:keys [somef vf kf initk]
           :or {vf identity kf identity somef some? initk nil}}]
  ;; marked as an object of its own class (vs.core/rt-typed, a deftype instance's mark): unmarked, core reads a reify as
  ;; the map of its two fields. MEASURED without it: (vec (iteration …)) answered the two entries
  (vs.core/rt-typed
   (reify
     clojure.lang.Seqable
     (seq [_]
       ((fn next [ret]
          (when (somef ret)
            (cons (vf ret)
                  (when-some [k (kf ret)]
                    (lazy-seq (next (step k)))))))
        (step initk)))
     clojure.lang.IReduceInit
     (reduce [_ rf init]
       (loop [acc init ret (step initk)]
         (if (somef ret)
           (let [acc (rf acc (vf ret))]
             (if (reduced? acc)
               @acc
               (if-some [k (kf ret)]
                 (recur acc (step k))
                 acc)))
           acc))))
   2))

(defn pmap
  "clojure.core/pmap as a value (`(partial pmap f)`, `(apply pmap [f c])`): VS's own is a macro, over the same calls."
  ([f coll] (thread-pmap f coll))
  ([f coll & colls] (apply map f coll colls)))
