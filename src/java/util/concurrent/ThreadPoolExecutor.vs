(ns java.util.concurrent.ThreadPoolExecutor
  "java.util.concurrent.ThreadPoolExecutor — the ExecutorService every java.util.concurrent.Executors factory
   answers (UP1 A6c; A6-CONTRACT.md §4). Multi-threaded, as every `vs` run is (2026-11-27; before, clinj's synchronous
   executor: a task ran to completion when submitted, awaitTermination never waited, and the periodic schedules threw
   \"needs a thread\"): each task runs on a worker (a core future, java.util.concurrent.FutureTask/-spawn); invokeAll
   waits for every task, invokeAny for the first success, awaitTermination for every task after shutdown; schedule
   waits its delay on the worker; scheduleAtFixedRate / scheduleWithFixedDelay repeat until cancelled or shut down.

   A task runs as a pool thread would run it — with NO thread bindings: every dynamic var bound by the caller
   reads its root value inside the task (each bound var pushed at the value its oldest binding frame saved), as
   Clojure's executor tasks see no binding conveyance. execute swallows a task's throw (the JDK hands it to the
   pool thread's uncaught-exception handler); submit keeps it for the future's get.

   {:vs-type \"java.util.concurrent.ThreadPoolExecutor\" :state <atom {:shutdown :tasks :pool}>}: :tasks the
   FutureTasks not yet seen settled (pruned at each submit), :done the count of those that settled. The pool's sizes
   are the run's workers, not the factory's count." {:vs/lang true}
  (:require [vs.interop :as i]
            [Thread :as arm]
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

;; ── the executor ───────────────────────────────────────────────────────────
(defn -new
  "an executor (pool: the factory's description, for toString)"
  [pool]
  (i/new-object "java.util.concurrent.ThreadPoolExecutor" {:state (atom {:shutdown false :tasks [] :done 0 :pool pool})}))

(defn -st [this] (deref (get this :state)))

(defn -check-open! [this task]
  (when (nil? task) (i/throw! "java.lang.NullPointerException" nil))
  (when (true? (get (-st this) :shutdown))
    (i/throw! "java.util.concurrent.RejectedExecutionException"
              (str "Task " (i/class-name-of task) " rejected from " (i/invoke this "toString")))))

(defn -track! [this f]
  (swap! (get this :state)
         (fn [st] (let [ts (get st :tasks)
                        live (vec (remove ft/-settled? ts))]
                    (assoc st :tasks (conj live f) :done (+ (get st :done) (- (count ts) (count live)))))))
  f)

(defn -submit [this task]
  (-check-open! this task)
  (-track! this (ft/-spawn task -isolated)))

(defn -execute [this task]
  (-check-open! this task)
  (-track! this (ft/-spawn (fn [] (try (ft/-call-task task) (catch :default e nil))) -isolated))
  nil)

(defn -invoke-all
  ([this tasks] (-invoke-all this tasks nil))
  ([this tasks ms]
   (when (nil? tasks) (i/throw! "java.lang.NullPointerException" nil))
   (let [fs (vec (map (fn [t] (-submit this t)) tasks))
         end (if (nil? ms) nil (+ (ft/-now-ms) ms))]
     (doseq [f fs]
       (when-not (ft/-await f (if (nil? end) nil (max 0 (- end (ft/-now-ms)))))
         (i/invoke f "cancel" true)))
     fs)))

(defn -invoke-any
  ([this tasks] (-invoke-any this tasks nil))
  ([this tasks ms]
   (when (nil? tasks) (i/throw! "java.lang.NullPointerException" nil))
   (when (empty? tasks) (i/throw! "java.lang.IllegalArgumentException" nil))
   (let [fs (vec (map (fn [t] (-submit this t)) tasks))
         won (fn [] (some (fn [f] (when (= (get (deref (get f :state)) :status) :done) f)) fs))
         all (fn [] (every? ft/-settled? fs))]
     (when-not (ft/-wait-until (fn [] (or (won) (all))) ms)
       (doseq [f fs] (i/invoke f "cancel" true))
       (i/throw! "java.util.concurrent.TimeoutException" nil))
     (if-let [f (won)]
       (do (doseq [g fs] (when-not (identical? g f) (i/invoke g "cancel" true)))
           (get (deref (get f :state)) :value))
       (throw (ft/-execution-exception (get (deref (get (last fs) :state)) :error)))))))

(defn -terminated? [this]
  (let [st (-st this)] (and (true? (get st :shutdown)) (every? ft/-settled? (get st :tasks)))))

(defn -completed-count [this]
  (let [st (-st this)] (+ (get st :done) (count (filter ft/-settled? (get st :tasks))))))

(defn -to-string [this]
  (let [st (-st this) ts (get st :tasks) live (count (remove ft/-settled? ts))]
    (str "java.util.concurrent.ThreadPoolExecutor["
         (cond (-terminated? this) "Terminated" (true? (get st :shutdown)) "Shutting down" :else "Running")
         ", pool size = " (available-processors) ", active threads = " live ", queued tasks = 0, completed tasks = "
         (-completed-count this) "]")))

(defn -shutdown! [this]
  (swap! (get this :state) (fn [st] (assoc st :shutdown true)))
  nil)

(defn -shutdown-now! [this]
  (-shutdown! this)
  (vec (keep (fn [f] (let [st (deref (get f :state))]
                       (when (and (= (get st :status) :new) (i/invoke f "cancel" true)) (get st :task))))
             (get (-st this) :tasks))))

(defn -schedule [this task ms]
  (-submit this (fn [] (when (> ms 0) (arm/sleep ms)) (ft/-call-task task))))

(defn -periodic
  "a task repeated on a worker: first after initial ms, then every period ms (fixed rate: from each start; fixed
   delay: from each end), until the future is cancelled or the executor shut down; a throw ends it (get rethrows)"
  [this task initial period rate?]
  (-check-open! this task)
  (let [f (ft/-future {:status :new :value nil :error nil :task nil})
        live? (fn [] (and (= (get (deref (get f :state)) :status) :running) (not (true? (get (-st this) :shutdown)))))
        body (fn []
               (when (> initial 0) (arm/sleep initial))
               (loop []
                 (when (live?)
                   (let [t0 (ft/-now-ms)]
                     (ft/-call-task task)
                     (let [wait (if rate? (- period (- (ft/-now-ms) t0)) period)]
                       (when (> wait 0) (arm/sleep wait)))
                     (recur)))))]
    (swap! (get f :state) (fn [st] (assoc st :task body)))
    (reset! (get f :worker) (future (ft/-run! f -isolated)))
    (-track! this f)))

(i/register-class! "java.util.concurrent.ThreadPoolExecutor"
  {:super "java.util.concurrent.AbstractExecutorService"
   :interfaces ["java.util.concurrent.ExecutorService" "java.util.concurrent.Executor" "java.lang.AutoCloseable"
                "java.util.concurrent.ScheduledExecutorService"]
   :methods
   {"execute"     (fn [this task] (-execute this task))
    "submit"      (fn
                    ([this task] (-submit this task))
                    ([this task result] (-submit this (fn [] (ft/-call-task task) result))))
    "invokeAll"   (fn ([this tasks] (-invoke-all this tasks)) ([this tasks timeout unit] (-invoke-all this tasks (ft/-ms timeout unit))))
    "invokeAny"   (fn ([this tasks] (-invoke-any this tasks)) ([this tasks timeout unit] (-invoke-any this tasks (ft/-ms timeout unit))))
    "schedule"    (fn [this task delay unit] (-schedule this task (ft/-ms delay unit)))
    "scheduleAtFixedRate" (fn [this task initial period unit]
                            (-periodic this task (ft/-ms initial unit) (ft/-ms period unit) true))
    "scheduleWithFixedDelay" (fn [this task initial delay unit]
                               (-periodic this task (ft/-ms initial unit) (ft/-ms delay unit) false))
    "shutdown"    (fn [this] (-shutdown! this))
    "shutdownNow" (fn [this] (-shutdown-now! this))
    "close"       (fn [this] (-shutdown! this) (ft/-wait-until (fn [] (-terminated? this)) nil) nil)
    "isShutdown"  (fn [this] (true? (get (-st this) :shutdown)))
    "isTerminated" (fn [this] (-terminated? this))
    "awaitTermination" (fn [this timeout unit] (ft/-wait-until (fn [] (-terminated? this)) (ft/-ms timeout unit)))
    "getCompletedTaskCount" (fn [this] (-completed-count this))
    "getTaskCount" (fn [this] (+ (get (-st this) :done) (count (get (-st this) :tasks))))
    "getActiveCount" (fn [this] (count (remove ft/-settled? (get (-st this) :tasks))))
    "getPoolSize" (fn [this] (available-processors))
    "toString"    (fn [this] (-to-string this))}})
