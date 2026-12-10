(ns java.util.concurrent.CompletableFuture
  "java.util.concurrent.CompletableFuture — the JDK surface (UP1 A6c; A6-CONTRACT.md §4). Multi-threaded, as every `vs`
   run is (2026-11-27; before, one thread: an *Async stage ran at once and join / get of an incomplete future threw
   \"no other thread can complete\"): supplyAsync / runAsync / completeAsync run on a worker (a core future), or on
   the executor given; join / get wait until another thread completes the future (get's timed form for at most that
   long); orTimeout / completeOnTimeout start a timer on a worker; delayedExecutor's tasks wait their delay on one.
   A dependent stage runs on the thread that completes its source (the most recent first, as the JDK's dependent
   stack pops); completing and registering are compare-and-set loops over the one state atom, so a dependent
   registered while another thread completes runs exactly once.

   The JDK's exception rules: a stage whose function throws completes with a CompletionException wrapping the throw
   (one already a CompletionException is kept); a dependent of a failed stage completes with the failure wrapped
   the same way; completeExceptionally stores its argument as given. join throws the stored CompletionException
   (wrapping a raw one), get throws ExecutionException with the underlying cause, a cancelled future throws
   CancellationException from both; exceptionally / handle / whenComplete see the stored exception.
   {:vs-type \"java.util.concurrent.CompletableFuture\" :state <atom> :vs-deref <thunk>} — deref is get's." {:vs/lang true}
  (:require [vs.interop :as i]
            [Thread :as arm]
            [java.util.AbstractCollection :as ac]
            [java.util.concurrent.FutureTask :as ft]
            [java.util.concurrent.ExecutionException]
            [java.util.concurrent.CompletionException]
            [java.util.concurrent.CancellationException]
            [java.util.concurrent.TimeoutException])
  (:refer-clojure :exclude [hash]))

;; ── states ────────────────────────────────────────────────────────────────────────────────────────────────────
(defn -st [cf] (deref (get cf :state)))
(defn -status [cf] (get (-st cf) :status))
(defn -done? [cf] (not (= (-status cf) :pending)))

(defn -completion? [e] (and (map? e) (i/instance-of? "java.util.concurrent.CompletionException" e)))
(defn -cancellation? [e] (and (map? e) (i/instance-of? "java.util.concurrent.CancellationException" e)))

(defn -wrap
  "a stage failure as the JDK stores it: a CompletionException wrapping e (e itself when it is one)"
  [e]
  (if (-completion? e) e (i/throwable "java.util.concurrent.CompletionException" (ft/-throwable-text e) e)))

(defn -cause
  "the underlying failure of a stored exception (a CompletionException's cause)"
  [e]
  (if (and (-completion? e) (not (nil? (get e :cause)))) (get e :cause) e))

(declare -settle! -get -join)

(defn -new-cf []
  (let [a (atom {:status :pending :value nil :error nil :deps [] :timeout nil})
        cf {:vs-type "java.util.concurrent.CompletableFuture" :state a}]
    (assoc cf :vs-deref (fn [] (-get cf)))))

(defn -settle!
  "completes cf (if it is still pending) as status :done / :failed with value or error; runs its dependents, the
   most recently registered first. True when this call completed it (one compare-and-set wins among threads)."
  [cf status value error]
  (let [a (get cf :state)]
    (loop []
      (let [st (deref a)]
        (cond (not (= (get st :status) :pending)) false
              (compare-and-set! a st (assoc st :status status :value value :error error :deps []))
              (do (doseq [d (reverse (get st :deps))] (d)) true)
              :else (recur))))))

(defn -when-done!
  "calls f (of no args) once cf is complete: now, or by the thread that completes it"
  [cf f]
  (let [a (get cf :state)]
    (loop []
      (let [st (deref a)]
        (cond (not (= (get st :status) :pending)) (f)
              (compare-and-set! a st (assoc st :deps (conj (get st :deps) f))) nil
              :else (recur))))))

(defn -async!
  "runs thunk on a worker (a core future), or through executor's execute when one is given"
  [executor thunk]
  (if (nil? executor)
    (do (future (thunk)) nil)
    (i/invoke executor "execute" (fn [] (thunk)))))

(defn -outcome
  "[:ok v] or [:err e] of calling thunk"
  [thunk]
  (try [:ok (thunk)] (catch :default e [:err e])))

(defn -settle-with!
  "completes dst from an outcome: a value, or the throw wrapped as a stage failure"
  [dst r]
  (if (= (first r) :ok) (-settle! dst :done (second r) nil) (-settle! dst :failed nil (-wrap (second r)))))

(defn -stage
  "a new future completed from src: on success by (on-ok value) — its value, or its throw wrapped; on failure by
   (on-err error) when given, else the failure wrapped"
  [src on-ok on-err]
  (let [dst (-new-cf)]
    (-when-done! src
      (fn []
        (let [st (-st src)]
          (if (= (get st :status) :done)
            (-settle-with! dst (-outcome (fn [] (on-ok (get st :value)))))
            (if (nil? on-err)
              (-settle! dst :failed nil (-wrap (get st :error)))
              (-settle-with! dst (-outcome (fn [] (on-err (get st :error))))))))))
    dst))

;; ── reading ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn -await!
  "waits until another thread completes cf (ms: at most that long — then TimeoutException, get's timed form)"
  ([cf] (-await! cf nil))
  ([cf ms]
   (when-not (ft/-wait-until (fn [] (-done? cf)) ms)
     (i/throw! "java.util.concurrent.TimeoutException" nil))))

(defn -timer!
  "after ms on a worker: cf completed by (settle cf), when it is still pending"
  [cf ms settle]
  (future (when (> ms 0) (arm/sleep ms)) (settle cf))
  cf)

(defn -join [cf]
  (-await! cf)
  (let [st (-st cf) e (get st :error)]
    (cond (= (get st :status) :done) (get st :value)
          (-cancellation? e) (throw e)
          :else (throw (-wrap e)))))

(defn -get [cf & [ms]]
  (-await! cf ms)
  (let [st (-st cf) e (get st :error)]
    (cond (= (get st :status) :done) (get st :value)
          (-cancellation? e) (throw e)
          :else (throw (ft/-execution-exception (-cause e))))))

;; ── the statics ───────────────────────────────────────────────────────────────────────────────────────────────
(defn completedFuture [v] (let [cf (-new-cf)] (-settle! cf :done v nil) cf))
(defn completedStage [v] (completedFuture v))
(defn failedFuture [e]
  (when (nil? e) (i/throw! "java.lang.NullPointerException" nil))
  (let [cf (-new-cf)] (-settle! cf :failed nil e) cf))
(defn failedStage [e] (failedFuture e))

(defn -supply
  "a Supplier's value: a ValueScript fn called, a shim's get (or a Callable's call)"
  [s]
  (if (and (not (fn? s)) (ac/-shim? s) (ac/-has-method? s "get")) (i/invoke s "get") (ft/-call-task s)))

(defn supplyAsync
  "CompletableFuture/supplyAsync: the supplier run on a worker, or on the executor given"
  ([supplier] (supplyAsync supplier nil))
  ([supplier executor]
   (let [cf (-new-cf)] (-async! executor (fn [] (-settle-with! cf (-outcome (fn [] (-supply supplier)))))) cf)))

(defn runAsync
  "CompletableFuture/runAsync: the runnable run on a worker, or on the executor given"
  ([runnable] (runAsync runnable nil))
  ([runnable executor]
   (let [cf (-new-cf)] (-async! executor (fn [] (-settle-with! cf (-outcome (fn [] (ft/-call-task runnable) nil))))) cf)))

(defn -futures [cfs]
  (if (and (= 1 (count cfs)) (not (map? (first cfs))) (or (vector? (first cfs)) (seq? (first cfs)) (< 0 (vs.core/rt-arr-kind (first cfs))))) (vec (first cfs)) (vec cfs)))

(defn allOf
  "CompletableFuture/allOf: completes (nil) when every future has; failed (the first failure, wrapped) when one failed"
  [& cfs]
  (let [fs (-futures cfs) dst (-new-cf)
        check (fn []
                (when (every? -done? fs)
                  (let [bad (first (filter (fn [f] (not (= (-status f) :done))) fs))]
                    (if (nil? bad) (-settle! dst :done nil nil) (-settle! dst :failed nil (-wrap (get (-st bad) :error)))))))]
    (if (empty? fs) (-settle! dst :done nil nil) (doseq [f fs] (-when-done! f check)))
    dst))

(defn anyOf
  "CompletableFuture/anyOf: completes as the first future to complete (the first already complete, in order)"
  [& cfs]
  (let [fs (-futures cfs) dst (-new-cf)
        relay (fn [f] (fn [] (let [st (-st f)]
                               (if (= (get st :status) :done)
                                 (-settle! dst :done (get st :value) nil)
                                 (-settle! dst :failed nil (-wrap (get st :error)))))))
        ready (first (filter -done? fs))]
    (if (nil? ready) (doseq [f fs] (-when-done! f (relay f))) ((relay ready)))
    dst))

(i/register-class! "java.util.concurrent.CompletableFuture$DelayedExecutor"
  {:super "java.lang.Object"
   :interfaces ["java.util.concurrent.Executor"]
   :methods {"execute" (fn [this task]
                         (let [ms (get this :ms) ex (get this :executor)]
                           (future (when (> ms 0) (arm/sleep ms))
                                   (if (nil? ex) (ft/-call-task task) (i/invoke ex "execute" task)))
                           nil))}})

(defn delayedExecutor
  "CompletableFuture/delayedExecutor (delay unit [executor]): an Executor whose tasks wait delay on a worker, then
   run there (or on executor)"
  ([d unit] (delayedExecutor d unit nil))
  ([d unit executor]
   (i/new-object "java.util.concurrent.CompletableFuture$DelayedExecutor" {:ms (ft/-ms d unit) :executor executor})))

;; ── the class ─────────────────────────────────────────────────────────────────────────────────────────────────
(defn -fn1 [f x] (ac/-fn1 f x "apply"))
(defn -fn2 [f x y] (ac/-fn2 f x y "apply"))
(defn -accept1 [f x] (ac/-fn1 f x "accept") nil)
(defn -run0 [f] (ft/-call-task f) nil)

(defn -then-compose [src f]
  (let [dst (-new-cf)]
    (-when-done! src
      (fn []
        (let [st (-st src)]
          (if (= (get st :status) :done)
            (let [r (-outcome (fn [] (-fn1 f (get st :value))))]
              (if (= (first r) :ok)
                (let [inner (second r)]
                  (-when-done! inner (fn [] (let [is (-st inner)]
                                              (if (= (get is :status) :done)
                                                (-settle! dst :done (get is :value) nil)
                                                (-settle! dst :failed nil (-wrap (get is :error))))))))
                (-settle! dst :failed nil (-wrap (second r)))))
            (-settle! dst :failed nil (-wrap (get st :error)))))))
    dst))

(defn -both [a b f]
  (let [dst (-new-cf)
        go (fn []
             (when (and (-done? a) (-done? b))
               (let [sa (-st a) sb (-st b)]
                 (cond (not (= (get sa :status) :done)) (-settle! dst :failed nil (-wrap (get sa :error)))
                       (not (= (get sb :status) :done)) (-settle! dst :failed nil (-wrap (get sb :error)))
                       :else (-settle-with! dst (-outcome (fn [] (f (get sa :value) (get sb :value)))))))))]
    (-when-done! a go)
    (-when-done! b go)
    dst))

(defn -either [a b f]
  (let [dst (-new-cf)
        go (fn [src] (fn [] (let [st (-st src)]
                              (if (= (get st :status) :done)
                                (-settle-with! dst (-outcome (fn [] (f (get st :value)))))
                                (-settle! dst :failed nil (-wrap (get st :error)))))))]
    (-when-done! a (go a))
    (-when-done! b (go b))
    dst))

(defn -handle [src f]
  (let [dst (-new-cf)]
    (-when-done! src (fn [] (let [st (-st src)]
                              (-settle-with! dst (-outcome (fn [] (-fn2 f (get st :value) (get st :error))))))))
    dst))

(defn -when-complete [src f]
  (let [dst (-new-cf)]
    (-when-done! src
      (fn []
        (let [st (-st src)
              r (-outcome (fn [] (ac/-fn2 f (get st :value) (get st :error) "accept")))]
          (cond (not (= (get st :status) :done)) (-settle! dst :failed nil (-wrap (get st :error)))
                (= (first r) :err) (-settle! dst :failed nil (-wrap (second r)))
                :else (-settle! dst :done (get st :value) nil)))))
    dst))

(defn -to-string [cf]
  (let [st (-st cf) n (count (get st :deps))]
    (str "java.util.concurrent.CompletableFuture@" (hash (get cf :state))
         (cond (= (get st :status) :done) "[Completed normally]"
               (= (get st :status) :pending) (if (= n 0) "[Incomplete]" (str "[Not completed, " n " dependents]"))
               :else (str "[Completed exceptionally: " (ft/-throwable-text (get st :error)) "]")))))

(defn -cancel! [cf]
  (-settle! cf :failed nil (i/throwable "java.util.concurrent.CancellationException" nil nil))
  (-cancellation? (get (-st cf) :error)))

(i/register-class! "java.util.concurrent.CompletableFuture"
  {:super "java.lang.Object"
   :interfaces ["java.util.concurrent.Future" "java.util.concurrent.CompletionStage"]
   :ctor (fn [] (-new-cf))
   :methods
   {"complete"              (fn [this v] (-settle! this :done v nil))
    "completeExceptionally" (fn [this e] (when (nil? e) (i/throw! "java.lang.NullPointerException" nil))
                              (-settle! this :failed nil e))
    "completeAsync"         (fn ([this supplier] (-async! nil (fn [] (-settle-with! this (-outcome (fn [] (-supply supplier)))))) this)
                                ([this supplier executor] (-async! executor (fn [] (-settle-with! this (-outcome (fn [] (-supply supplier)))))) this))
    "cancel"                (fn [this interrupt?] (-cancel! this))
    "obtrudeValue"          (fn [this v] (swap! (get this :state) (fn [st] (assoc st :status :done :value v :error nil))) nil)
    "obtrudeException"      (fn [this e] (swap! (get this :state) (fn [st] (assoc st :status :failed :value nil :error e))) nil)
    "isDone"                (fn [this] (-done? this))
    "isCancelled"           (fn [this] (and (= (-status this) :failed) (-cancellation? (get (-st this) :error))))
    "isCompletedExceptionally" (fn [this] (= (-status this) :failed))
    "join"                  (fn [this] (-join this))
    "get"                   (fn ([this] (-get this)) ([this timeout unit] (-get this (ft/-ms timeout unit))))
    "getNow"                (fn [this default] (if (-done? this) (-join this) default))
    "resultNow"             (fn [this] (if (= (-status this) :done) (get (-st this) :value)
                                           (i/throw! "java.lang.IllegalStateException" "Task has not completed normally")))
    "exceptionNow"          (fn [this] (if (= (-status this) :failed) (-cause (get (-st this) :error))
                                           (i/throw! "java.lang.IllegalStateException" "Task has not completed exceptionally")))
    "state"                 (fn [this] (let [s (-status this)]
                                         (cond (= s :done) "SUCCESS" (= s :pending) "RUNNING"
                                               (-cancellation? (get (-st this) :error)) "CANCELLED" :else "FAILED")))
    "getNumberOfDependents" (fn [this] (count (get (-st this) :deps)))
    "orTimeout"             (fn [this t unit]
                              (-timer! this (ft/-ms t unit)
                                       (fn [cf] (-settle! cf :failed nil (i/throwable "java.util.concurrent.TimeoutException" nil nil)))))
    "completeOnTimeout"     (fn [this v t unit] (-timer! this (ft/-ms t unit) (fn [cf] (-settle! cf :done v nil))))
    "thenApply"             (fn [this f] (-stage this (fn [v] (-fn1 f v)) nil))
    "thenApplyAsync"        (fn ([this f] (-stage this (fn [v] (-fn1 f v)) nil)) ([this f ex] (-stage this (fn [v] (-fn1 f v)) nil)))
    "thenAccept"            (fn [this f] (-stage this (fn [v] (-accept1 f v)) nil))
    "thenAcceptAsync"       (fn ([this f] (-stage this (fn [v] (-accept1 f v)) nil)) ([this f ex] (-stage this (fn [v] (-accept1 f v)) nil)))
    "thenRun"               (fn [this f] (-stage this (fn [v] (-run0 f)) nil))
    "thenRunAsync"          (fn ([this f] (-stage this (fn [v] (-run0 f)) nil)) ([this f ex] (-stage this (fn [v] (-run0 f)) nil)))
    "thenCompose"           (fn [this f] (-then-compose this f))
    "thenComposeAsync"      (fn ([this f] (-then-compose this f)) ([this f ex] (-then-compose this f)))
    "thenCombine"           (fn [this other f] (-both this other (fn [a b] (-fn2 f a b))))
    "thenCombineAsync"      (fn ([this other f] (-both this other (fn [a b] (-fn2 f a b))))
                                ([this other f ex] (-both this other (fn [a b] (-fn2 f a b)))))
    "thenAcceptBoth"        (fn [this other f] (-both this other (fn [a b] (ac/-fn2 f a b "accept") nil)))
    "runAfterBoth"          (fn [this other f] (-both this other (fn [a b] (-run0 f))))
    "applyToEither"         (fn [this other f] (-either this other (fn [v] (-fn1 f v))))
    "acceptEither"          (fn [this other f] (-either this other (fn [v] (-accept1 f v))))
    "runAfterEither"        (fn [this other f] (-either this other (fn [v] (-run0 f))))
    "exceptionally"         (fn [this f] (-stage this (fn [v] v) (fn [e] (-fn1 f e))))
    "exceptionallyCompose"  (fn [this f] (let [dst (-new-cf)]
                                           (-when-done! this
                                             (fn [] (let [st (-st this)]
                                                      (if (= (get st :status) :done)
                                                        (-settle! dst :done (get st :value) nil)
                                                        (let [inner (-fn1 f (get st :error))]
                                                          (-when-done! inner (fn [] (let [is (-st inner)]
                                                                                      (-settle! dst (get is :status) (get is :value) (get is :error))))))))))
                                           dst))
    "handle"                (fn [this f] (-handle this f))
    "handleAsync"           (fn ([this f] (-handle this f)) ([this f ex] (-handle this f)))
    "whenComplete"          (fn [this f] (-when-complete this f))
    "whenCompleteAsync"     (fn ([this f] (-when-complete this f)) ([this f ex] (-when-complete this f)))
    "toCompletableFuture"   (fn [this] this)
    "copy"                  (fn [this] (-stage this (fn [v] v) nil))
    "toString"              (fn [this] (-to-string this))}})
