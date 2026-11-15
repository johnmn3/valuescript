(ns java.util.concurrent.FutureTask
  "java.util.concurrent.FutureTask — the Future the executors answer (UP1 A6c; A6-CONTRACT.md §4; clinj's
   synchronous executor model: a task runs to completion when it is submitted, so every future is done).

   {:vs-type \"java.util.concurrent.FutureTask\" :state <atom {:status :done|:failed|:cancelled|:new :value :error
   :task}> :vs-deref <fn>}: get answers the value, or throws java.util.concurrent.ExecutionException whose cause is
   the task's throwable (CancellationException when cancelled). :vs-deref is the thunk a core deref of a Future
   would call (`(deref fut)` / `@fut` — core deref serves atoms, volatiles and delays only at this commit; see
   A6c-REPORT.md)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.concurrent.ExecutionException]
            [java.util.concurrent.CancellationException]))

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

(defn -get [this]
  (let [st (deref (get this :state))
        s  (get st :status)]
    (cond (= s :done) (get st :value)
          (= s :failed) (throw (-execution-exception (get st :error)))
          (= s :cancelled) (i/throw! "java.util.concurrent.CancellationException" nil)
          :else (i/throw! "java.lang.IllegalStateException"
                          "FutureTask.get: the task has not run and no other thread will run it (single-threaded ValueScript)"))))

(defn -future
  "a FutureTask over task, in state st"
  [st]
  (let [a (atom st)
        f {:vs-type "java.util.concurrent.FutureTask" :state a}]
    (assoc f :vs-deref (fn [] (-get f)))))

(defn -run!
  "runs the future's task (if it has not run) through runner (a fn of the task's thunk): its value or its throw"
  [fut runner]
  (let [a (get fut :state)]
    (when (= (get (deref a) :status) :new)
      (let [task (get (deref a) :task)
            r (try [:ok (runner (fn [] (-call-task task)))] (catch :default e [:err e]))]
        (reset! a (if (= (first r) :ok)
                    {:status :done :value (second r) :error nil :task nil}
                    {:status :failed :value nil :error (second r) :task nil}))))
    fut))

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
   {"get"         (fn ([this] (-get this)) ([this timeout unit] (-get this)))
    "run"         (fn [this] (-run! this (fn [thunk] (thunk))) nil)
    "isDone"      (fn [this] (not (= (get (deref (get this :state)) :status) :new)))
    "isCancelled" (fn [this] (= (get (deref (get this :state)) :status) :cancelled))
    "cancel"      (fn [this interrupt?]
                    (let [a (get this :state)]
                      (if (= (get (deref a) :status) :new)
                        (do (reset! a {:status :cancelled :value nil :error nil :task nil}) true)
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
