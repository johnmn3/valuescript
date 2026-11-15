(ns clojure.walk
  "clojure.walk — BRIDGE: the core's carried clojure.walk (UP1 C3, prog--clojure-walk--* in core.vs) postdates the baked
   binaries, so a program compiled against them trips on clojure.walk/walk at the first call. lib_chain composes this
   file for a requirer until the artifact serves prog--clojure-walk--* (its second grep then skips it), so the bridge
   removes itself at the re-bake. Implements Clojure's walk contract over the runtime's collections: a list stays a
   list, another seq a seq, a vector a vector, a set a set, a map a map; a defrecord instance (a map carrying a string
   :vs-type) keeps its type, its walked entries conj'd back onto it." {:vs/lang true})

(defn- record? [x]
  (and (map? x) (not (set? x)) (string? (:vs-type x))))

(defn walk
  "inner of each element of form, outer of the rebuilt form."
  [inner outer form]
  (cond
    (list? form)
    (outer (apply list (map inner form)))

    (seq? form)
    (outer (doall (map inner form)))

    (record? form)
    (outer (reduce (fn [r e] (conj r [(inner (nth e 0)) (inner (nth e 1))])) form form))

    (map? form)
    (outer (into {} (map (fn [e] [(inner (nth e 0)) (inner (nth e 1))]) form)))

    (vector? form)
    (outer (mapv inner form))

    (set? form)
    (outer (into #{} (map inner form)))

    :else (outer form)))

(defn postwalk
  "depth-first post-order rewrite of form by f."
  [f form]
  (walk (fn [x] (postwalk f x)) f form))

(defn prewalk
  "depth-first pre-order rewrite of form by f."
  [f form]
  (walk (fn [x] (prewalk f x)) identity (f form)))
