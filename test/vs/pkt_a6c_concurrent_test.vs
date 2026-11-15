(ns pkt-a6c-concurrent-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.concurrent.Executors]
            [java.util.concurrent.TimeUnit]
            [java.util.concurrent.ConcurrentHashMap]
            [java.util.concurrent.CountDownLatch]
            [java.util.concurrent.atomic.AtomicLong]
            [java.util.concurrent.atomic.AtomicInteger]
            [java.util.concurrent.atomic.AtomicReference]
            [java.util.concurrent.atomic.AtomicBoolean]))

;; UP1 A6c — java.util.concurrent under A6-CONTRACT.md (clinj's synchronous executor model). The executor rows of
;; the corpus (c0331 c0347–c0351) spelled through vs.interop: (.submit ex f) is (i/invoke ex "submit" f). Expected
;; values are the JDK's. A Future is read with get (core deref of a Future is not served at this commit).

(defn inv
  "(.m o args…) through vs.interop with fixed arities (never (apply i/invoke …): A6d measured a variadic arity
   mis-dispatched when called as a value)"
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b))
  ([o m a b c] (i/invoke o m a b c))
  ([o m a b c d] (i/invoke o m a b c d)))
(def ^:dynamic *vtx* 1)
(def ^:dynamic *other* :root)

(deftest executor-rows
  (testing "c0331: an executor task runs with no thread bindings (the row's own [...] literal: its do item runs after
            the submit to its left — program-runtime.wat $sv_hoistl, d3b19c01)"
    (is (= [1 1]
           (binding [*vtx* 2]
             (let [ex (java.util.concurrent.Executors/newSingleThreadExecutor) r (atom nil)]
               (try [(inv (inv ex "submit" (fn [] *vtx*)) "get")
                     (do (inv ex "execute" (fn [] (reset! r *vtx*)))
                         (inv ex "shutdown")
                         (inv ex "awaitTermination" 5 java.util.concurrent.TimeUnit/SECONDS)
                         @r)]
                    (finally (inv ex "shutdown"))))))))
  (testing "nested bindings: every bound var reads its root inside a task, and the caller's bindings come back"
    (is (= [[1 :root] 3 :x]
           (binding [*vtx* 2]
             (binding [*vtx* 3 *other* :x]
               (let [ex (java.util.concurrent.Executors/newCachedThreadPool)
                     v (inv (inv ex "submit" (fn [] [*vtx* *other*])) "get")]
                 [v *vtx* *other*]))))))
  (testing "c0347: invokeAll answers done futures"
    (is (= [3 true [1 2 3]]
           (let [ex (java.util.concurrent.Executors/newFixedThreadPool 2)
                 fs (inv ex "invokeAll" [(fn [] 1) (fn [] 2) (fn [] 3)])]
             (try [(count fs) (every? (fn [f] (inv f "isDone")) fs) (mapv (fn [f] (inv f "get")) fs)]
                  (finally (inv ex "shutdown")))))))
  (testing "c0348: a failing task is done; get raises ExecutionException with the task's throw as its cause"
    (is (= [2 true [:ee "boom" "java.util.concurrent.ExecutionException"] 2]
           (let [ex (java.util.concurrent.Executors/newFixedThreadPool 2)
                 fs (inv ex "invokeAll" [(fn [] (throw (ex-info "boom" {}))) (fn [] 2)])]
             (try [(count fs) (inv (first fs) "isDone")
                   (try (inv (first fs) "get")
                        (catch :default e [:ee (ex-message (get e :cause)) (i/class-name-of e)]))
                   (inv (second fs) "get")]
                  (finally (inv ex "shutdown")))))))
  (testing "c0349: invokeAll of no tasks, and with a timeout"
    (is (= [0 [1]]
           (let [ex (java.util.concurrent.Executors/newFixedThreadPool 2)]
             (try [(count (inv ex "invokeAll" []))
                   (mapv (fn [f] (inv f "get")) (inv ex "invokeAll" [(fn [] 1)] 5 java.util.concurrent.TimeUnit/SECONDS))]
                  (finally (inv ex "shutdown")))))))
  (testing "c0350 / c0351: invokeAny skips failures; all failing is ExecutionException, none is IllegalArgumentException"
    (let [ex (java.util.concurrent.Executors/newFixedThreadPool 2)]
      (is (= [7 8] [(inv ex "invokeAny" [(fn [] 7)])
                    (inv ex "invokeAny" [(fn [] (throw (ex-info "x" {}))) (fn [] 8)])]))
      (is (= "java.util.concurrent.ExecutionException"
             (try (inv ex "invokeAny" [(fn [] (throw (ex-info "x" {})))]) (catch :default e (i/class-name-of e)))))
      (is (= "java.lang.IllegalArgumentException"
             (try (inv ex "invokeAny" []) (catch :default e (i/class-name-of e)))))))
  (testing "after shutdown a task is rejected"
    (let [ex (java.util.concurrent.Executors/newSingleThreadExecutor)]
      (inv ex "shutdown")
      (is (= [true true "java.util.concurrent.RejectedExecutionException"]
             [(inv ex "isShutdown") (inv ex "isTerminated")
              (try (inv ex "submit" (fn [] 1)) (catch :default e (i/class-name-of e)))])))))

(deftest time-units
  (let [s java.util.concurrent.TimeUnit/SECONDS]
    (is (= 5000 (inv s "toMillis" 5)))
    (is (= 180000 (inv java.util.concurrent.TimeUnit/MILLISECONDS "convert" 3 java.util.concurrent.TimeUnit/MINUTES)))
    (is (= 1 (inv java.util.concurrent.TimeUnit/HOURS "convert" 7199999 java.util.concurrent.TimeUnit/MILLISECONDS)))
    (is (= 9223372036854775807 (inv java.util.concurrent.TimeUnit/DAYS "toNanos" 200000)))
    (is (= ["SECONDS" 3] [(inv s "toString") (inv s "ordinal")]))
    (is (= java.util.concurrent.TimeUnit/HOURS (java.util.concurrent.TimeUnit/valueOf "HOURS")))
    (is (= "No enum constant java.util.concurrent.TimeUnit.X"
           (try (java.util.concurrent.TimeUnit/valueOf "X") (catch :default e (ex-message e)))))))

(deftest atomics
  (let [a (i/construct "java.util.concurrent.atomic.AtomicLong" 5)]
    (is (= [6 6 16 true false 10 15 "15"]
           [(inv a "incrementAndGet") (inv a "getAndAdd" 10) (inv a "get") (inv a "compareAndSet" 16 1)
            (inv a "compareAndSet" 16 2) (inv a "updateAndGet" (fn [x] (* x 10))) (inv a "accumulateAndGet" 5 +)
            (inv a "toString")])))
  (let [a (i/construct "java.util.concurrent.atomic.AtomicInteger" 2147483647)]
    (is (= [-2147483648 2147483647] [(inv a "incrementAndGet") (inv a "decrementAndGet")])))
  (let [a (i/construct "java.util.concurrent.atomic.AtomicReference" {:a 1})]
    (is (= [true {:b 2} false {:b 2 :z 0} "{:b 2, :z 0}"]
           (let [v (inv a "get")]
             [(inv a "compareAndSet" v {:b 2}) (inv a "get") (inv a "compareAndSet" {:a 1} {:c 3})
              (inv a "updateAndGet" (fn [m] (assoc m :z 0))) (inv a "toString")]))))
  (let [a (i/construct "java.util.concurrent.atomic.AtomicBoolean")]
    (is (= [true true true "false"]
           [(inv a "compareAndSet" false true) (inv a "get") (inv a "getAndSet" false) (inv a "toString")]))))

(deftest concurrent-hash-map
  (let [m (i/construct "java.util.concurrent.ConcurrentHashMap")]
    (is (= [nil 1 nil 3 "c!" 12 12 3 true :d]
           [(inv m "put" "a" 1) (inv m "put" "a" 2) (inv m "putIfAbsent" "b" 3) (inv m "putIfAbsent" "b" 4)
            (inv m "computeIfAbsent" "c" (fn [k] (str k "!"))) (inv m "merge" "a" 10 +) (inv m "get" "a")
            (inv m "size") (inv m "containsKey" "b") (inv m "getOrDefault" "zz" :d)]))
    (is (= "{a=12, b=3, c=c!}" (inv m "toString")))
    (is (= [["a" "b" "c"] [12 3 "c!"] [["a" 12] ["b" 3] ["c" "c!"]]]
           [(inv m "keySet") (inv m "values") (inv m "entrySet")]))
    (is (= "java.lang.NullPointerException" (try (inv m "put" nil 1) (catch :default e (i/class-name-of e)))))
    (is (= [3 false 2 true] [(inv m "remove" "b") (inv m "remove" "a" 99) (inv m "size") (inv m "equals" {"a" 12 "c" "c!"})]))))

(deftest count-down-latch
  (let [l (i/construct "java.util.concurrent.CountDownLatch" 2)
        ex (java.util.concurrent.Executors/newFixedThreadPool 2)]
    (inv ex "execute" (fn [] (inv l "countDown")))
    (inv ex "execute" (fn [] (inv l "countDown")))
    (is (= [0 true nil] [(inv l "getCount") (inv l "await" 1 java.util.concurrent.TimeUnit/SECONDS) (inv l "await")]))))
