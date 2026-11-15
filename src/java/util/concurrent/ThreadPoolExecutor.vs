(ns java.util.concurrent.ThreadPoolExecutor
  "java.util.concurrent.ThreadPoolExecutor — the ExecutorService every java.util.concurrent.Executors factory
   answers (UP1 A6c; A6-CONTRACT.md §4). Synchronous, as clinj's executor is: a task submitted runs to completion
   at once, so invokeAll answers done futures and awaitTermination never waits.

   A task runs as a pool thread would run it — with NO thread bindings: every dynamic var bound by the caller
   reads its root value inside the task (each bound var pushed at the value its oldest binding frame saved), as
   Clojure's executor tasks see no binding conveyance. execute swallows a task's throw (the JDK hands it to the
   pool thread's uncaught-exception handler); submit keeps it for the future's get.

   {:vs-type \"java.util.concurrent.ThreadPoolExecutor\" :state <atom {:shutdown :completed :pool}>}.
   Named limits: real parallelism; scheduleAtFixedRate / scheduleWithFixedDelay (they need a thread); schedule
   runs its task at once (the delay is not waited)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.concurrent.FutureTask :as ft]
            [java.util.concurrent.ExecutionException]
            [java.util.concurrent.RejectedExecutionException]))

;; ── running a task with no thread bindings ────────────────────────────────────────────────────────────────────
;; The binding stack (core.vs DYNAMIC BINDINGS; kernel bnd.vs, L05 C7): frames [name value name value …], oldest first,
;; read through the program-runtime's own rows (vs.core/rt-bind-stack, rt-state-acc-has?, rt-seqat) — a frame holds the
;; values it BINDS; the root of a bound var is the var table's row (vs.core/rt-var-root of the var rt-var-named answers).
;; MEASURED before (builder f1e5bf58, pkt_a6c_concurrent_test executor-rows): the frame's value slot was read as the root,
;; so a task re-bound every var to the caller's binding — [2 2] for [1 1], [[2 :x] 3 :x] for [[1 :root] 3 :x].
(defn -binding-roots
  "{var-name root-value} of every var bound on this thread, or {} when none is"
  []
  (let [s (vs.core/rt-bind-stack)]
    (loop [j 0 r {}]
      (if (true? (vs.core/rt-state-acc-has? s j))
        (let [fr (vs.core/rt-seqat s 3 j)
              r2 (loop [k 0 r r]
                   (if (true? (vs.core/rt-state-acc-has? fr k))
                     (let [nm (vs.core/rt-seqat fr 3 k)]
                       (recur (+ k 2) (if (contains? r nm) r (assoc r nm (vs.core/rt-var-root (vs.core/rt-var-named nm))))))
                     r))]
          (recur (+ j 1) r2))
        r))))

(defn -isolated
  "calls thunk as a pool thread would: every bound var at its root"
  [thunk]
  (let [roots (-binding-roots)]
    (if (empty? roots)
      (thunk)
      (do (push-thread-bindings roots)
          (try (thunk) (finally (pop-thread-bindings)))))))

;; ── the executor ──────────────────────────────────────────────────────────────────────────────────────────────
(defn -new
  "an executor (pool: the factory's description, for toString)"
  [pool]
  (i/new-object "java.util.concurrent.ThreadPoolExecutor" {:state (atom {:shutdown false :completed 0 :pool pool})}))

(defn -check-open! [this task]
  (when (nil? task) (i/throw! "java.lang.NullPointerException" nil))
  (when (true? (get (deref (get this :state)) :shutdown))
    (i/throw! "java.util.concurrent.RejectedExecutionException"
              (str "Task " (i/class-name-of task) " rejected from " (i/invoke this "toString")))))

(defn -done! [this]
  (swap! (get this :state) (fn [st] (assoc st :completed (+ 1 (get st :completed))))))

(defn -submit [this task]
  (-check-open! this task)
  (let [f (ft/-completed task -isolated)]
    (-done! this)
    f))

(defn -execute [this task]
  (-check-open! this task)
  (try (-isolated (fn [] (ft/-call-task task))) (catch :default e nil))
  (-done! this)
  nil)

(defn -invoke-all [this tasks]
  (when (nil? tasks) (i/throw! "java.lang.NullPointerException" nil))
  (vec (map (fn [t] (-submit this t)) tasks)))

(defn -invoke-any [this tasks]
  (when (nil? tasks) (i/throw! "java.lang.NullPointerException" nil))
  (when (empty? tasks) (i/throw! "java.lang.IllegalArgumentException" nil))
  (loop [ts (seq tasks) last-error nil]
    (if (nil? ts)
      (throw (ft/-execution-exception last-error))
      (let [f  (-submit this (first ts))
            st (deref (get f :state))]
        (if (= (get st :status) :done)
          (get st :value)
          (recur (next ts) (get st :error)))))))

(defn -to-string [this]
  (let [st (deref (get this :state))]
    (str "java.util.concurrent.ThreadPoolExecutor[" (if (true? (get st :shutdown)) "Terminated" "Running")
         ", pool size = 0, active threads = 0, queued tasks = 0, completed tasks = " (get st :completed) "]")))

(defn -shutdown! [this]
  (swap! (get this :state) (fn [st] (assoc st :shutdown true)))
  nil)

(i/register-class! "java.util.concurrent.ThreadPoolExecutor"
  {:super "java.util.concurrent.AbstractExecutorService"
   :interfaces ["java.util.concurrent.ExecutorService" "java.util.concurrent.Executor" "java.lang.AutoCloseable"
                "java.util.concurrent.ScheduledExecutorService"]
   :methods
   {"execute"     (fn [this task] (-execute this task))
    "submit"      (fn
                    ([this task] (-submit this task))
                    ([this task result] (-submit this (fn [] (ft/-call-task task) result))))
    "invokeAll"   (fn ([this tasks] (-invoke-all this tasks)) ([this tasks timeout unit] (-invoke-all this tasks)))
    "invokeAny"   (fn ([this tasks] (-invoke-any this tasks)) ([this tasks timeout unit] (-invoke-any this tasks)))
    "schedule"    (fn [this task delay unit] (-submit this task))
    "scheduleAtFixedRate" (fn [this task initial period unit]
                            (i/throw! "java.lang.UnsupportedOperationException"
                                      "scheduleAtFixedRate: a periodic task needs a thread (single-threaded ValueScript)"))
    "scheduleWithFixedDelay" (fn [this task initial delay unit]
                               (i/throw! "java.lang.UnsupportedOperationException"
                                         "scheduleWithFixedDelay: a periodic task needs a thread (single-threaded ValueScript)"))
    "shutdown"    (fn [this] (-shutdown! this))
    "shutdownNow" (fn [this] (-shutdown! this) [])
    "close"       (fn [this] (-shutdown! this))
    "isShutdown"  (fn [this] (true? (get (deref (get this :state)) :shutdown)))
    "isTerminated" (fn [this] (true? (get (deref (get this :state)) :shutdown)))
    "awaitTermination" (fn [this timeout unit] (true? (get (deref (get this :state)) :shutdown)))
    "getCompletedTaskCount" (fn [this] (get (deref (get this :state)) :completed))
    "getTaskCount" (fn [this] (get (deref (get this :state)) :completed))
    "getActiveCount" (fn [this] 0)
    "getPoolSize" (fn [this] 0)
    "toString"    (fn [this] (-to-string this))}})
