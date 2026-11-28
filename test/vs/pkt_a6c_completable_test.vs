(ns pkt-a6c-completable-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.concurrent.CompletableFuture :as CF]))

;; UP1 A6c — java.util.concurrent.CompletableFuture (multi-threaded: its async work runs on the workers). The expected values are the corpus's
;; `interop / completable future` rows (JVM-only today), spelled through vs.interop; (.getCause e) is read as
;; (:cause e) until A6a's Throwable methods load.

(defn inv
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b))
  ([o m a b c] (i/invoke o m a b c)))
(defn new-cf [] (i/construct "java.util.concurrent.CompletableFuture"))
(defn cause [e] (get e :cause))

(deftest completion
  (testing "a no-arg future completes once"
    (is (= [true false 1 1 true 1]
           (let [c (new-cf)] (vector (inv c "complete" 1) (inv c "complete" 2) (inv c "get") (inv c "join") (inv c "isDone")
                                     (inv c "getNow" :d))))))
  (testing "an incomplete future is not done and getNow answers the default"
    (is (= [false :d nil false false]
           (let [c (new-cf)] (vector (inv c "isDone") (inv c "getNow" :d) (inv c "getNow" nil) (inv c "isCancelled")
                                     (inv c "isCompletedExceptionally"))))))
  (testing "cancel after completion does nothing; a cancelled future raises CancellationException everywhere"
    (is (= [false false 1] (let [c (new-cf)] (inv c "complete" 1) (vector (inv c "cancel" true) (inv c "isCancelled") (inv c "join")))))
    (is (= [[:cx nil true] [:cx nil true] [:cx nil true]]
           (let [c (new-cf)]
             (inv c "cancel" false)
             (mapv (fn [f] (try (f) (catch :default e [:cx (ex-message e) (i/instance-of? "java.lang.IllegalStateException" e)])))
                   [(fn [] (inv c "get")) (fn [] (inv c "join")) (fn [] (inv c "getNow" 1))]))))))

(deftest exceptions
  (testing "a stored CompletionException with no cause: get wraps it, join rethrows it"
    (is (= [[true "java.util.concurrent.CompletionException: m"] [true "m"]]
           (let [x (i/construct "java.util.concurrent.CompletionException" "m" nil) c (new-cf)]
             (inv c "completeExceptionally" x)
             (vector (try (inv c "get") (catch :default e [(= x (cause e)) (ex-message e)]))
                     (try (inv c "join") (catch :default e [(= x e) (ex-message e)])))))))
  (testing "completedFuture and failedFuture"
    (is (= [1 true true "java.lang.IllegalStateException: f" "f"]
           (let [ok (CF/completedFuture 1) bad (CF/failedFuture (i/construct "java.lang.IllegalStateException" "f"))]
             (vector (inv ok "join") (inv bad "isDone") (inv bad "isCompletedExceptionally")
                     (try (inv bad "join") (catch :default e (ex-message e)))
                     (try (inv bad "get") (catch :default e (ex-message (cause e)))))))))
  (testing "a failing supplyAsync: join, get and exceptionally"
    (is (= [[:ce "java.lang.IllegalStateException: sup"] [:ee "sup"] [true "sup"]]
           (let [c (CF/supplyAsync (fn [] (throw (i/construct "java.lang.IllegalStateException" "sup"))))]
             (vector (try (inv c "join") (catch :default e [:ce (ex-message e)]))
                     (try (inv c "get") (catch :default e [:ee (ex-message (cause e))]))
                     (inv (inv c "exceptionally" (fn [e] [(i/instance-of? "java.util.concurrent.CompletionException" e)
                                                          (ex-message (cause e))])) "join"))))))
  (testing "a dependent reuses a stored CompletionException rather than wrapping it again"
    (is (= [true true]
           (let [x (i/construct "java.util.concurrent.CompletionException" (i/construct "java.lang.IllegalStateException" "boom"))
                 c (new-cf) d (inv c "thenApply" inc)]
             (inv c "completeExceptionally" x)
             (vector (try (inv d "join") (catch :default e (= x e)))
                     (= (try (inv d "join") (catch :default e e)) (try (inv d "join") (catch :default e e)))))))))

(deftest dependents
  (testing "a dependent registered before completion runs on completion"
    (is (= [false :pending true true 40]
           (let [c (new-cf) d (inv c "thenApply" (fn [x] (* 10 x)))]
             (vector (inv d "isDone") (inv d "getNow" :pending) (inv c "complete" 4) (inv d "isDone") (inv d "join"))))))
  (testing "dependents registered before completion run last-registered first"
    (is (= [4 3 2 1 0]
           (let [c (new-cf) a (atom [])]
             (doseq [k (range 5)] (inv c "thenRun" (fn [] (swap! a conj k))))
             (inv c "complete" :go)
             @a))))
  (testing "combinators"
    (is (= [6 14 nil :b [nil "java.lang.RuntimeException"]]
           (vector (inv (inv (CF/completedFuture 2) "thenCombine" (CF/completedFuture 3) *) "join")
                   (inv (inv (CF/completedFuture 2) "thenCompose" (fn [x] (CF/completedFuture (* x 7)))) "join")
                   (inv (CF/allOf (CF/completedFuture 1) (CF/completedFuture 2)) "join")
                   (inv (CF/anyOf (new-cf) (CF/completedFuture :b)) "join")
                   (inv (inv (CF/failedFuture (i/construct "java.lang.RuntimeException" "x")) "handle"
                             (fn [v e] [v (i/class-name-of e)])) "join")))))
  (testing "a timeout's timer completes the future (a worker waits it out); get waits at most its time — the JDK's
            TimeoutException when no thread completed it (every `vs` run is multi-threaded: join / get wait)"
    (is (= ["java.util.concurrent.CompletionException" "java.util.concurrent.TimeoutException"]
           (try (inv (inv (new-cf) "orTimeout" 1 nil) "join") (catch :default e [(i/class-name-of e) (i/class-name-of (cause e))]))))
    (is (= 9 (inv (inv (new-cf) "completeOnTimeout" 9 1 nil) "join")))
    (is (= "java.util.concurrent.TimeoutException"
           (try (inv (new-cf) "get" 20 java.util.concurrent.TimeUnit/MILLISECONDS) (catch :default e (i/class-name-of e)))))))
