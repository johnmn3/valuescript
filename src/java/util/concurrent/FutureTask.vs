(ns java.util.concurrent.FutureTask
  "java.util.concurrent.FutureTask — the Future the executors answer (UP1 A6c; A6-CONTRACT.md §4). Multi-threaded, as
   every `vs` run is (2026-11-27; before, clinj's synchronous model: a task ran when submitted): an executor runs the
   task on a worker (a core future, :worker), and get blocks until it is done — on that future, or, for a task some
   other thread runs, by -wait-until. The run is claimed (:new -> :running by compare-and-set), so a task runs once.

   {:vs-type \"java.util.concurrent.FutureTask\" :state <atom {:status :done|:failed|:cancelled|:new|:running :value
   :error :task}> :worker <atom: the core future running it, or nil> :vs-deref <fn>}: get answers the value, or throws
   java.util.concurrent.ExecutionException whose cause is the task's throwable (CancellationException when cancelled;
   TimeoutException when a timed get ran out). :vs-deref is the thunk a core deref of a Future
   would call (`(deref fut)` / `@fut` — core deref serves atoms, volatiles and delays only at this commit; see
   A6c-REPORT.md)." {:vs/lang true}
  (:require [vs.interop :as i]
            [Thread :as arm]
            [java.util.concurrent.ExecutionException]
            [java.util.concurrent.CancellationException]
            [java.util.concurrent.TimeoutException]))

;; ── waiting on another thread ────────────────────────────────────────────────────────
(defn -now-ms [] (/ (System/nanoTime) 1000000.0))

(defn -wait-until
  "blocks this thread until (done?) answers true: true; false when ms (nil: no bound) ran out first. A short spin,
   then 1 ms sleeps (the Thread/sleep arm) — the state is in the shared memory every worker reads"
  [done? ms]
  (let [end (if (nil? ms) nil (+ (-now-ms) ms))]
    (loop [i 0]
      (cond (done?) true
            (and (not (nil? end)) (>= (-now-ms) end)) false
            :else (do (when (>= i 64) (arm/sleep 1)) (recur (+ i 1)))))))

(defn -ms
  "a timeout and its TimeUnit as milliseconds"
  [t unit]
  (if (nil? unit) t (i/invoke unit "toMillis" t)))

(defn -throwable-text
  "Throwable.toString of a thrown value: its class name, then \": message\" when it has one"
  [e]
  (let [m (if (map? e) (get e :message) (if (string? e) e nil))]
    (str (or (i/class-name-of e) "java.lang.NullPointerException") (if (nil? m) "" (str ": " m)))))

(defn -execution-exception
  "new ExecutionException(cause): the cause's toString as the message"
  [e]
  (i/throwable "java.util.concurrent.ExecutionException" (-throwable-text e) e))

(defn -call-task
  "runs a task: a ValueScript fn is called; a Callable answers its call, a Runnable runs (nil)"
  [task]
  (cond
    (fn? task) (task)
    (and (map? task) (not (nil? (i/find-method (i/class-name-of task) "call")))) (i/invoke task "call" )
    (and (map? task) (not (nil? (i/find-method (i/class-name-of task) "run")))) (do (i/invoke task "run") nil)
    (nil? task) (i/throw! "java.lang.NullPointerException" nil)
    :else (i/throw! "java.lang.ClassCastException"
                    (str "class " (i/class-name-of task) " cannot be cast to class java.util.concurrent.Callable"))))

(defn -settled? [this] (not (contains? #{:new :running} (get (deref (get this :state)) :status))))

(defn -await
  "waits until the task is settled — on its worker future when an executor runs it, else by -wait-until; false when
   ms (nil: no bound) ran out first"
  [this ms]
  (or (-settled? this)
      (let [w (deref (get this :worker))]
        (if (future? w)
          (do (if (nil? ms) (deref w) (deref w ms nil)) (or (-settled? this) (-wait-until (fn [] (-settled? this)) 0)))
          (-wait-until (fn [] (-settled? this)) ms)))))

(defn -get
  ([this] (-get this nil))
  ([this ms]
   (when-not (-await this ms) (i/throw! "java.util.concurrent.TimeoutException" nil))
   (let [st (deref (get this :state))
         s  (get st :status)]
     (cond (= s :done) (get st :value)
           (= s :failed) (throw (-execution-exception (get st :error)))
           :else (i/throw! "java.util.concurrent.CancellationException" nil)))))

(defn -future
  "a FutureTask over task, in state st"
  [st]
  (let [a (atom st)
        f {:vs-type "java.util.concurrent.FutureTask" :state a :worker (atom nil)}]
    (assoc f :vs-deref (fn [] (-get f)))))

(defn -run!
  "runs the future's task, when this call claims it (:new -> :running), through runner (a fn of the task's thunk):
   its value or its throw settles the future"
  [fut runner]
  (let [a (get fut :state)
        st (deref a)]
    (when (if (= (get st :status) :new) (compare-and-set! a st (assoc st :status :running)) false)
      (let [r (try [:ok (runner (fn [] (-call-task (get st :task))))] (catch :default e [:err e]))]
        ;; settled only while still :running — a cancel that landed during the run stands
        (swap! a (fn [cur] (if (= (get cur :status) :running)
                             (if (= (first r) :ok)
                               {:status :done :value (second r) :error nil :task nil}
                               {:status :failed :value nil :error (second r) :task nil})
                             cur)))))
    fut))

(defn -spawn
  "a FutureTask whose task a worker runs (a core future) through runner"
  [task runner]
  (let [f (-future {:status :new :value nil :error nil :task task})]
    (reset! (get f :worker) (future (-run! f runner)))
    f))

(defn -completed
  "a FutureTask that has run task through runner (a fn of the task's thunk)"
  [task runner]
  (-run! (-future {:status :new :value nil :error nil :task task}) runner))

(i/register-class! "java.util.concurrent.FutureTask"
  {:super "java.lang.Object"
   :interfaces ["java.util.concurrent.RunnableFuture" "java.util.concurrent.Future" "java.lang.Runnable"]
   :ctor (fn
           ([task] (-future {:status :new :value nil :error nil :task task}))
           ([runnable result] (-future {:status :new :value nil :error nil
                                        :task (fn [] (-call-task runnable) result)})))
   :methods
   {"get"         (fn ([this] (-get this)) ([this timeout unit] (-get this (-ms timeout unit))))
    "run"         (fn [this] (-run! this (fn [thunk] (thunk))) nil)
    "isDone"      (fn [this] (-settled? this))
    "isCancelled" (fn [this] (= (get (deref (get this :state)) :status) :cancelled))
    "cancel"      (fn [this interrupt?]
                    ;; a task not yet settled is cancelled (a running one finishes unseen: no interrupt here);
                    ;; get then throws CancellationException
                    (let [a (get this :state) st (deref a)]
                      (if (contains? #{:new :running} (get st :status))
                        (compare-and-set! a st {:status :cancelled :value nil :error nil :task nil})
                        false)))
    "resultNow"   (fn [this]
                    (let [st (deref (get this :state))]
                      (if (= (get st :status) :done)
                        (get st :value)
                        (i/throw! "java.lang.IllegalStateException"
                                  (if (= (get st :status) :failed) "Task completed with exception"
                                      (if (= (get st :status) :cancelled) "Task was cancelled" "Task has not completed"))))))
    "exceptionNow" (fn [this]
                     (let [st (deref (get this :state))]
                       (if (= (get st :status) :failed)
                         (get st :error)
                         (i/throw! "java.lang.IllegalStateException"
                                   (if (= (get st :status) :done) "Task completed with a result"
                                       (if (= (get st :status) :cancelled) "Task was cancelled" "Task has not completed"))))))
    "state"       (fn [this]
                    (let [s (get (deref (get this :state)) :status)]
                      (cond (= s :done) "SUCCESS" (= s :failed) "FAILED" (= s :cancelled) "CANCELLED" :else "RUNNING")))
    "toString"    (fn [this]
                    (let [s (get (deref (get this :state)) :status)]
                      (str "java.util.concurrent.FutureTask["
                           (cond (= s :done) "Completed normally"
                                 (= s :failed) (str "Completed exceptionally: " (-throwable-text (get (deref (get this :state)) :error)))
                                 (= s :cancelled) "Cancelled"
                                 :else "Not completed")
                           "]")))}})
