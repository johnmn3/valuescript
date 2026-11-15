(ns js.Promise
  "js.Promise — JavaScript's Promise (CLJSJ; docs/cljs-compat/design.md §5). A promise is a box holding its state
   (an atom: :pending, :fulfilled or :rejected, its value, the reactions waiting on it). Reactions run as microtasks
   in vs.cljs's loop, in registration order, after the task that settles the promise — so a program that uses
   promises ends with (vs.cljs/run-loop!) (the DOM host's loop runs it for a page). A thenable is adopted through its
   then. Promise.resolve / reject / all / allSettled / race / any are served; a rejection nobody handles is reported
   when the loop drains." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn- arg [args k] (nth args k nil))

(defn promise? [x] (and (map? x) (= (get x :vs-type) "js.Promise")))

(defn make-pending []
  (assoc (j/make-box "js.Promise" []) :vs-state (atom {:s :pending :v nil :reactions [] :handled false})))

(defn- state [p] (deref (get p :vs-state)))

(defn- run-reaction [r s v]
  ;; r: [on-fulfilled on-rejected next-resolve next-reject]
  (let [h (if (= s :fulfilled) (nth r 0) (nth r 1))]
    (if (or (fn? h) (and (map? h) (fn? (get h :vs-call))))
      (let [out (try [:ok (j/call-flex h [v])] (catch :default e [:err e]))]
        (if (= (nth out 0) :ok) ((nth r 2) (nth out 1)) ((nth r 3) (nth out 1))))
      (if (= s :fulfilled) ((nth r 2) v) ((nth r 3) v)))))

(defn- settle! [p s v]
  (let [st (state p)]
    (when (= (get st :s) :pending)
      (reset! (get p :vs-state) (assoc st :s s :v v :reactions []))
      (doseq [r (get st :reactions)] (j/queue-microtask! (fn [] (run-reaction r s v))))
      (when (and (= s :rejected) (empty? (get st :reactions)))
        (j/queue-microtask! (fn [] (j/queue-microtask!
                                     (fn [] (when (not (get (state p) :handled))
                                              (j/report-error "promise" v))))))))
    nil))

(declare resolve!)

(defn- thenable-then [v]
  (cond (promise? v) :promise
        (j/box? v) (let [t (j/get-prop v "then")] (if (or (fn? t) (and (map? t) (fn? (get t :vs-call)))) t nil))
        :else nil))

(defn reject! [p e] (settle! p :rejected e))

(defn resolve!
  "resolves p with v: a promise or thenable is adopted, anything else fulfils p"
  [p v]
  (cond
    (identical? (get p :vs-state) (get v :vs-state)) (reject! p (j/js-error "js.TypeError" "Chaining cycle detected for promise"))
    (promise? v) (do (swap! (get v :vs-state) assoc :handled true)
                     (let [st (state v)]
                       (if (= (get st :s) :pending)
                         (swap! (get v :vs-state) (fn [st] (update st :reactions conj
                                [nil nil (fn [x] (resolve! p x)) (fn [e] (reject! p e))])))
                         (j/queue-microtask! (fn [] (if (= (get st :s) :fulfilled) (resolve! p (get st :v)) (reject! p (get st :v))))))))
    :else (let [t (thenable-then v)]
            (if (nil? t)
              (settle! p :fulfilled v)
              (j/queue-microtask!
                (fn [] (let [done (atom false)]
                         (try (j/call* t [(fn [x] (when (not @done) (reset! done true) (resolve! p x)))
                                          (fn [e] (when (not @done) (reset! done true) (reject! p e)))])
                              (catch :default e (when (not @done) (reset! done true) (reject! p e))))))))))
  nil)

(defn then!
  "p.then(on-fulfilled, on-rejected): a new promise settled by the handler's answer (or p's own outcome when the
   handler is missing)"
  [p on-ok on-err]
  (let [p2 (make-pending)
        r [on-ok on-err (fn [x] (resolve! p2 x)) (fn [e] (reject! p2 e))]
        st (state p)]
    (swap! (get p :vs-state) assoc :handled true)
    (if (= (get st :s) :pending)
      (swap! (get p :vs-state) (fn [st] (update st :reactions conj r)))
      (j/queue-microtask! (fn [] (run-reaction r (get st :s) (get st :v)))))
    p2))

(defn resolved [v] (if (promise? v) v (let [p (make-pending)] (resolve! p v) p)))
(defn rejected [e] (let [p (make-pending)] (reject! p e) p))

(defn create
  "new Promise(executor): the executor called with resolve and reject, now; a throw rejects"
  [executor]
  (let [p (make-pending)
        res (fn [& a] (resolve! p (arg a 0)))
        rej (fn [& a] (reject! p (arg a 0)))]
    (try (j/call-flex executor [res rej]) (catch :default e (reject! p e)))
    p))

(defn- items [it] (vec (if (nil? it) [] it)))

(defn all [it]
  (let [xs (items it) n (count xs) out (atom (vec (repeat n nil))) left (atom n) p (make-pending)]
    (if (= n 0)
      (resolve! p (j/array-of []))
      (doseq [k (range n)]
        (then! (resolved (nth xs k))
               (fn [v] (swap! out assoc k v) (when (= 0 (swap! left dec)) (resolve! p (j/array-of (deref out)))))
               (fn [e] (reject! p e)))))
    p))

(defn all-settled [it]
  (let [xs (items it) n (count xs) out (atom (vec (repeat n nil))) left (atom n) p (make-pending)
        done (fn [k o] (swap! out assoc k o) (when (= 0 (swap! left dec)) (resolve! p (j/array-of (deref out)))))]
    (if (= n 0)
      (resolve! p (j/array-of []))
      (doseq [k (range n)]
        (then! (resolved (nth xs k))
               (fn [v] (done k (j/js-object "status" "fulfilled" "value" v)))
               (fn [e] (done k (j/js-object "status" "rejected" "reason" e))))))
    p))

(defn race [it]
  (let [p (make-pending)]
    (doseq [x (items it)] (then! (resolved x) (fn [v] (resolve! p v)) (fn [e] (reject! p e))))
    p))

(defn any-of [it]
  (let [xs (items it) n (count xs) left (atom n) p (make-pending)]
    (if (= n 0)
      (reject! p (j/js-error "js.AggregateError" "All promises were rejected"))
      (doseq [x xs]
        (then! (resolved x) (fn [v] (resolve! p v))
               (fn [_] (when (= 0 (swap! left dec)) (reject! p (j/js-error "js.AggregateError" "All promises were rejected")))))))
    p))

(j/register-class! "js.Promise"
  {:super "js.Object"
   :methods {"then" (fn [p & a] (then! p (arg a 0) (arg a 1)))
             "catch" (fn [p & a] (then! p nil (arg a 0)))
             "finally" (fn [p & a] (let [f (arg a 0)]
                                     (then! p (fn [v] (then! (resolved (j/call-flex f [])) (fn [_] v) nil))
                                              (fn [e] (then! (resolved (j/call-flex f [])) (fn [_] (rejected e)) nil)))))}})

(def ctor
  (j/register-global! "Promise"
    (j/make-ctor "js.Promise"
                 (fn [& a] (create (arg a 0)))
                 nil
                 [["resolve" (fn [& a] (resolved (arg a 0)))]
                  ["reject" (fn [& a] (rejected (arg a 0)))]
                  ["all" (fn [& a] (all (arg a 0)))]
                  ["allSettled" (fn [& a] (all-settled (arg a 0)))]
                  ["race" (fn [& a] (race (arg a 0)))]
                  ["any" (fn [& a] (any-of (arg a 0)))]])))
