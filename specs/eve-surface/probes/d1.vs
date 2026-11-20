;; E1 (EVE-IN-LANDING-PLAN): defect D1 reduced — eve.vec's TransientEveVector form (vec.cljc:672-693) without eve's tree.
;; Two producers, both on THE SESSION's route (the file defines macros): (1) a macro's expansion lost the reader's
;; ^:volatile-mutable mark on the field it passes through (analyzer.vs mx-call-loaded printed the value with pr-str), so
;; `(set! v …)` beside a closure in a method fell to the closure-boxing pass and the session faulted
;; (`out of bounds memory access` in program_runtime's cb_wrap_child / cb_derefwrap); (2) a macro calling
;; `(disj s k1 … k11)` — eve's parse-field — tripped `E … vs.core/set-disj-arm` (the VSv1 body of vs.core/vs-disj).
;; JVM Clojure 1.12.0: D1 [1 2 3 4] 4 9 1
(ns d1.main)
(defn- edit [v f] (f v))
(defmacro host-deftype [type-name fields & body]
  (list 'do `(deftype ~type-name ~fields ~@body) nil))
(defmacro hint-count [] (count (disj (set [:int32 :tag :line]) :cached :mutable :volatile-mutable :tag :derive
                                     :file :line :column :end-line :end-column :source)))
(do
  (host-deftype TV [^:volatile-mutable v sio]
    clojure.lang.ITransientCollection
    (conj [this x] (set! v (edit v #(conj % x))) this)
    (persistent [_] v)
    clojure.lang.Counted
    (count [_] (count v))
    clojure.lang.Indexed
    (nth [_ i] (nth v i))
    (nth [_ i nf] (nth v i nf)))
  (defn ->tv [v] (TV. v nil)))
(let [t (->tv [1 2])]
  (.conj t 3) (.conj t 4)
  (println "D1" (.persistent t) (.count t) (.nth t 9 9) (hint-count)))
