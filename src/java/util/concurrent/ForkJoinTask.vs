(ns java.util.concurrent.ForkJoinTask
  "java.util.concurrent.ForkJoinTask — the statics and methods clojure.core.reducers' fold calls (K6: next.jdbc requires
   clojure.core.reducers). A task is its fn, run once where it is joined or invoked: fork schedules nothing, so a fold
   over this pool is its serial reduction, with the same answer. Labeled distance: no work stealing." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -run-task [task]
  (let [st (get task :state)]
    (when-not (get (deref st) :done?)
      (let [v ((get task :f))]
        (reset! st {:done? true :value v})))
    (get (deref st) :value)))

(i/register-class! "java.util.concurrent.ForkJoinTask"
  {:super "java.lang.Object" :interfaces ["java.util.concurrent.Future" "java.io.Serializable"]
   :methods {"fork"   (fn [this] this)
             "join"   (fn [this] (-run-task this))
             "invoke" (fn [this] (-run-task this))
             "get"    (fn ([this] (-run-task this)) ([this n unit] (-run-task this)))
             "isDone" (fn [this] (boolean (get (deref (get this :state)) :done?)))}})

(defn adapt
  "ForkJoinTask.adapt(callable | runnable): a task of the fn"
  ([f] (i/new-object "java.util.concurrent.ForkJoinTask" {:f f :state (atom {:done? false :value nil})}))
  ([f result] (i/new-object "java.util.concurrent.ForkJoinTask" {:f (fn [] (f) result) :state (atom {:done? false :value nil})})))

(defn inForkJoinPool
  "ForkJoinTask.inForkJoinPool(): false — no task runs inside a pool's worker here"
  []
  false)
