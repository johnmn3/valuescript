(ns java.lang.Thread
  "java.lang.Thread — the JDK surface Clojure programs call, single-threaded as clinj's (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md): (Thread. f) then .start runs f at once — with no thread bindings, as a new
   JVM thread sees none — .join returns at once, the current thread is the one \"main\" thread. Thread/sleep is the
   program-runtime arm prog:Thread/sleep." {:vs/lang true}
  (:require [vs.interop :as i]
            [Thread :as arm]))

(def ids (atom 1))

(def main-thread {:vs-type "java.lang.Thread" :id 1 :name "main" :target nil})

(defn currentThread [] main-thread)

(defn sleep-ms
  "Thread/sleep's body: IllegalArgumentException for a negative time"
  [ms]
  (if (< ms 0)
    (i/throw! "java.lang.IllegalArgumentException" "timeout value is negative")
    (do (arm/sleep ms) nil)))

(defn sleep
  "Thread/sleep(ms) / (ms, nanos)"
  ([ms] (sleep-ms ms))
  ([ms nanos] (sleep-ms ms)))

(defn interrupted [] false)
(defn yield [] nil)
(defn onSpinWait [] nil)
(defn activeCount [] 1)
(defn getAllStackTraces [] {main-thread []})

(defn new-thread
  [target name]
  (let [id (swap! ids inc)]
    (i/new-object "java.lang.Thread" {:id id :target target :name (if (nil? name) (str "Thread-" (- id 2)) name)})))

(defn run!*
  "Thread.run: the target's run (a Clojure fn is a Runnable)"
  [t]
  (let [f (get t :target)]
    (cond (nil? f) nil
          (fn? f) (do (f) nil)
          :else (do (i/invoke f "run") nil))))

;; ── a started thread sees no thread bindings ─────────────────────────────────────────────────────────────────
;; Clojure conveys no dynamic bindings to a new Thread: inside it every var bound by the starter reads its root. The
;; binding stack (core.vs DYNAMIC BINDINGS; kernel bnd.vs, L05 C7): frames [name value name value …], oldest first, read
;; through the program runtime's rows (vs.core/rt-bind-stack, rt-state-acc-has?, rt-seqat) — a frame holds the values it
;; BINDS, and the var table keeps the roots (vs.core/rt-var-root of the var rt-var-named answers, the row Var.getRawRoot
;; reads). MEASURED before (builder f1e5bf58, pkt_a6a_lang_test thread-and-runtime): this read the frame's value slot as
;; the root, so the isolated frame re-bound every var to its current binding and the started thread answered [2 2] for
;; [1 2]. The same reading as java.util.concurrent.ThreadPoolExecutor's -binding-roots (A6c) — proposed to become this
;; one (a pool thread is a Thread), so one copy remains.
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
  "calls thunk as a new thread runs: every bound var at its root"
  [thunk]
  (let [roots (-binding-roots)]
    (if (empty? roots)
      (thunk)
      (do (push-thread-bindings roots)
          (try (thunk) (finally (pop-thread-bindings)))))))

(i/register-class! "java.lang.Thread"
  {:super "java.lang.Object"
   :interfaces ["java.lang.Runnable"]
   :ctor (fn ([] (new-thread nil nil))
             ([a] (if (string? a) (new-thread nil a) (new-thread a nil)))
             ([a b] (if (string? b) (new-thread a b) (new-thread b nil)))
             ([g target name] (new-thread target name)))
   :methods {"start"         (fn [this] (-isolated (fn [] (run!* this))))
             "run"           (fn [this] (run!* this))
             "join"          (fn ([this] nil) ([this ms] nil))
             "getName"       (fn [this] (get this :name))
             "setName"       (fn [this n] nil)
             "getId"         (fn [this] (get this :id))
             "threadId"      (fn [this] (get this :id))
             "isInterrupted" (fn [this] false)
             "interrupt"     (fn [this] nil)
             "isAlive"       (fn [this] (= (get this :id) 1))
             "isDaemon"      (fn [this] false)
             "setDaemon"     (fn [this on] nil)
             "getPriority"   (fn [this] 5)
             "setPriority"   (fn [this p] nil)
             "isVirtual"     (fn [this] false)
             "getStackTrace" (fn [this] [])
             "toString"      (fn [this] (str "Thread[#" (get this :id) "," (get this :name) ",5,main]"))}})
