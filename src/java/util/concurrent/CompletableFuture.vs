(ns java.util.concurrent.CompletableFuture
  "java.util.concurrent.CompletableFuture — the JDK surface (UP1 A6c; A6-CONTRACT.md §4) on one thread: an *Async
   stage runs its function at once (as the synchronous executors do), a future made with the constructor stays
   incomplete until complete / completeExceptionally / cancel / obtrude*, and the stages registered on it run then
   (the most recent first, as the JDK's dependent stack pops).

   The JDK's exception rules: a stage whose function throws completes with a CompletionException wrapping the throw
   (one already a CompletionException is kept); a dependent of a failed stage completes with the failure wrapped
   the same way; completeExceptionally stores its argument as given. join throws the stored CompletionException
   (wrapping a raw one), get throws ExecutionException with the underlying cause, a cancelled future throws
   CancellationException from both; exceptionally / handle / whenComplete see the stored exception.
   {:vs-type \"java.util.concurrent.CompletableFuture\" :state <atom> :vs-deref <thunk>} — deref is get's.

   Named limits: no thread can complete a future while join / get waits, so join / get of an incomplete future is
   IllegalStateException — or, after orTimeout / completeOnTimeout, the timeout's outcome (TimeoutException / the
   value) at once; delayedExecutor does not delay." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]
            [java.util.concurrent.FutureTask :as ft]
            [java.util.concurrent.ExecutionException]
            [java.util.concurrent.CompletionException]
            [java.util.concurrent.CancellationException]
            [java.util.concurrent.TimeoutException]))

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
   most recently registered first. True when this call completed it."
  [cf status value error]
  (let [a (get cf :state)
        st (deref a)]
    (if (not (= (get st :status) :pending))
      false
      (do (reset! a (assoc st :status status :value value :error error :deps []))
          (doseq [d (reverse (get st :deps))] (d))
          true))))

(defn -when-done!
  "calls f (of no args) once cf is complete: now, or when it completes"
  [cf f]
  (if (-done? cf)
    (f)
    (swap! (get cf :state) (fn [st] (assoc st :deps (conj (get st :deps) f))))))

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
  "an incomplete future at join / get: its timeout's outcome, else IllegalStateException (no thread can complete it)"
  [cf]
  (when (not (-done? cf))
    (let [t (get (-st cf) :timeout)]
      (cond (nil? t) (i/throw! "java.lang.IllegalStateException"
                               "CompletableFuture: waiting on an incomplete future that no other thread can complete (single-threaded ValueScript)")
            (= (first t) :fail) (-settle! cf :failed nil (i/throwable "java.util.concurrent.TimeoutException" nil nil))
            :else (-settle! cf :done (second t) nil)))))

(defn -join [cf]
  (-await! cf)
  (let [st (-st cf) e (get st :error)]
    (cond (= (get st :status) :done) (get st :value)
          (-cancellation? e) (throw e)
          :else (throw (-wrap e)))))

(defn -get [cf]
  (-await! cf)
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
  "CompletableFuture/supplyAsync: the supplier run at once (an executor argument is not needed to run it)"
  ([supplier] (let [cf (-new-cf)] (-settle-with! cf (-outcome (fn [] (-supply supplier)))) cf))
  ([supplier executor] (supplyAsync supplier)))

(defn runAsync
  ([runnable] (let [cf (-new-cf)] (-settle-with! cf (-outcome (fn [] (ft/-call-task runnable) nil))) cf))
  ([runnable executor] (runAsync runnable)))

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

(defn delayedExecutor [& args] (i/throw! "java.lang.UnsupportedOperationException" "CompletableFuture.delayedExecutor: no delay without a thread"))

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
    "completeAsync"         (fn ([this supplier] (-settle-with! this (-outcome (fn [] (-supply supplier)))) this)
                                ([this supplier executor] (-settle-with! this (-outcome (fn [] (-supply supplier)))) this))
    "cancel"                (fn [this interrupt?] (-cancel! this))
    "obtrudeValue"          (fn [this v] (swap! (get this :state) (fn [st] (assoc st :status :done :value v :error nil))) nil)
    "obtrudeException"      (fn [this e] (swap! (get this :state) (fn [st] (assoc st :status :failed :value nil :error e))) nil)
    "isDone"                (fn [this] (-done? this))
    "isCancelled"           (fn [this] (and (= (-status this) :failed) (-cancellation? (get (-st this) :error))))
    "isCompletedExceptionally" (fn [this] (= (-status this) :failed))
    "join"                  (fn [this] (-join this))
    "get"                   (fn ([this] (-get this)) ([this timeout unit] (-get this)))
    "getNow"                (fn [this default] (if (-done? this) (-join this) default))
    "resultNow"             (fn [this] (if (= (-status this) :done) (get (-st this) :value)
                                           (i/throw! "java.lang.IllegalStateException" "Task has not completed normally")))
    "exceptionNow"          (fn [this] (if (= (-status this) :failed) (-cause (get (-st this) :error))
                                           (i/throw! "java.lang.IllegalStateException" "Task has not completed exceptionally")))
    "state"                 (fn [this] (let [s (-status this)]
                                         (cond (= s :done) "SUCCESS" (= s :pending) "RUNNING"
                                               (-cancellation? (get (-st this) :error)) "CANCELLED" :else "FAILED")))
    "getNumberOfDependents" (fn [this] (count (get (-st this) :deps)))
    "orTimeout"             (fn [this t unit] (swap! (get this :state) (fn [st] (assoc st :timeout [:fail]))) this)
    "completeOnTimeout"     (fn [this v t unit] (swap! (get this :state) (fn [st] (assoc st :timeout [:value v]))) this)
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
