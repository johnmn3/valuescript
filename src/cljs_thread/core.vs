;; cljs_thread/core.vs — the cljs-thread API surface for VS programs (port packet P3).
;;
;; The surface the reagami-counter demo and its lineage use, under cljs-thread's own names, over
;; the machinery VS already has: vs.thread's mesh futures, kernel atoms in the shared slab, and
;; the runtime's var table. It is a SUBSET by design — what the demo touches — not the whole
;; cljs-thread library: no go/CPS, no injest, no db, no repl (see the work report for the full
;; inventory of what is implemented and what is named-not-implemented).
;;
;; SEMANTICS, against cljs-thread's (cljs-thread @ eve-external, VSv1's vendored copy identical):
;;
;;   (atom name v) / (atom v) — a shared atom. The named form is get-or-create in a registry
;;     every thread reads, so (atom ::state …) in two threads denotes ONE atom. The value is a
;;     real kernel atom: @, swap!, reset! reach the kernel's own (core.clj's forward a kernel
;;     atom to the language's swap!/reset!/deref).
;;   add-watch / remove-watch — THIS namespace's, referred (the demo's :require-macros wiring
;;     extended by one refer; see the report). A watch is registered with the LOGICAL THREAD
;;     in force at the call (see *current-thread*) and fires THERE: cljs-thread fires a watch
;;     on the watching thread, and the demo's renderer depends on it. Registration through
;;     vs.core/add-watch directly keeps the kernel's own behavior (fires on the writer's
;;     thread) and bypasses routing — the one place the subset's contract is narrower than
;;     CLJS's protocol dispatch, which VS's kernel atoms do not offer (core.vs deref/swap!/
;;     add-watch check the kernel ATOM type tag; no user type can join them).
;;     Mechanism: one native watch (the dispatcher, under ::ct-dispatch) is installed on each
;;     routed atom; on a write it runs same-owner watches inline and enqueues the rest into
;;     the owners' mailboxes. core.vs's set-broadcast-watch-fn is NOT used: it walls in-module
;;     (a host transport); delivery here rides mesh tasks instead.
;;   (future …) — the pool future: vs.thread/thread-future of the body thunk; @ blocks for the
;;     value, as cljs-thread's. Bindings in force at the call are conveyed (thread-future's own
;;     conveyance, Clojure's rule).
;;   (spawn …) — a named, long-lived LOGICAL thread: a mailbox in the shared registry, drained
;;     serially by one permanent loop task posted to the mesh at spawn time. A mesh slot is
;;     held by an unjoined future until it is claimed (vs.thread's join discipline), so loop
;;     tasks are posted once per named thread, never per call. spawn's answer is a handle
;;     (a map {:id … :vs-deref …}); its deref answers the spawn body's value, as cljs-thread's
;;     do-spawn answers its body's in-result.
;;   (in target …) — run the body on the target thread, answer through a derefable handle of
;;     the same shape; @ blocks until the body completes and answers its value, rethrowing the
;;     body's own error. Targets: a spawned thread's id, a spawn handle, a core worker handle,
;;     :core (the main thread — cooperative: its mailbox is pumped at its own waits in this
;;     API, the helping-wait shape; cljs-thread's screen thread likewise cannot block), and
;;     :pool (a pool future). An unspawned named target throws, loudly, at the call.
;;   (yield v) inside an in/spawn body — answers the call early with v; the body continues.
;;
;; CONVEYANCE. cljs-thread stringified bodies and eval'd them on the target because JS workers
;; share nothing. VS mesh threads share one heap, so bodies cross as closures — eve.thread.task's
;; own rule for a shared heap ("Where a pool's threads share the submitter's heap, work is a
;; closure"). The macros therefore take cljs-thread's argument grammar (macro-impl/parse-in:
;; [conveyer] {opts} body…) and the closure captures what the body references; the conveyer
;; vector is accepted for source compatibility and is redundant here (a permissive divergence:
;; a body may reference a local the vector omits). No eval anywhere.
;;
;; SERIAL LEG. With no mesh (mesh-active? false — a hostless run), everything degrades the way
;; vs.thread's own futures do: spawn runs its body inline, in runs inline, watches fire inline.
;; One thread exists, so owner delivery is that thread.
;;
;; WEDGES. An in-deref whose target thread's loop has not turned for 60 s throws
;; IllegalStateException instead of hanging forever (a hard trap in an item kills its loop
;; task; catchable errors are caught per item and delivered/recorded, never wedging the loop).

(ns cljs-thread.core {:vs/lang true}
  (:require [vs.base.thread :as thread]))

;; ── the current logical thread ───────────────────────────────────────
;; The named context a body runs in: :core on the main thread and anywhere outside a named
;; thread's item (pool futures included — a watch registered there is owned by :core and
;; delivered at :core's waits). A named thread's loop binds it to the thread's id per item.
(def ^:dynamic *current-thread* :core)

;; A library def's :dynamic meta is not applied by the current analyzer (a program's own
;; (def ^:dynamic *x* …) binds fine; the same def in a required .vs namespace throws
;; "Can't dynamically bind non-dynamic var" at the first binding) — so mark it explicitly.
;; The flag lives in the var's registry row, set once when this namespace initializes.
(vs.core/prog-h-var-set-dynamic! (var *current-thread*) true)

(defn current-thread
  "The logical thread in force here (a keyword): :core outside any named thread."
  [] *current-thread*)

;; ── registry ─────────────────────────────────────────────────────────
;; One atom in the shared slab (vs.thread's pool-state pattern: made by thread 0's top level,
;; read by every thread through the var). :threads {id {:queue [] :errors [] :heartbeat n
;; :loop-claimed bool :loop vfuture :spawned? bool}}, :names {atom-name atom},
;; :atoms {ext-cid {:watches [{:key k :fn f :owner id}] :dispatcher? bool}}.
(def -registry (vs.core/atom {:threads {} :names {} :atoms {}}))
(def -id-counter (vs.core/atom 0))

(defn- -gen-id []
  (keyword (str "thread-" (swap! -id-counter inc))))

(defn- -now-heartbeat [id]
  (get-in @-registry [:threads id :heartbeat]))

(defn- -ensure-thread!
  ([id] (-ensure-thread! id false))
  ([id spawned?]
   (when-not (get-in @-registry [:threads id])
     (swap! -registry (fn [m]
                        (if (get-in m [:threads id])
                          m
                          (assoc-in m [:threads id]
                                    {:queue [] :errors [] :heartbeat 0
                                     :loop-claimed false :loop nil :spawned? false})))))
   (when spawned?
     (swap! -registry assoc-in [:threads id :spawned?] true))
   nil))

;; ── items: what a mailbox holds ──────────────────────────────────────
;; {:fn (fn [yield] …) :reply <atom {:status :pending|:done|:err …}> or nil :kind :call|:boot|:watch}
;; An item runs on its owner's loop (or inline, serially); its reply settles exactly once —
;; at (yield v) when the body yields, else at the body's return; an error settles :err and is
;; also recorded in the thread's :errors.

(defn- -settle! [reply s]
  ;; settle a reply atom exactly once (pending -> s); true when this call settled it.
  ;; A swap! whose fn records the win: on a CAS retry the fn re-runs on the fresh value, so
  ;; the recorded win is the committed run's (the pattern vs.thread's take-worker! uses).
  (if reply
    (let [won (vs.core/atom false)]
      (swap! reply (fn [cur]
                     (reset! won false)
                     (if (= (:status cur) :pending)
                       (do (reset! won true) s)
                       cur)))
      @won)
    false))

(defn- -run-item! [id item]
  (let [reply (:reply item)
        yield-fn (fn [v] (-settle! reply {:status :done :value v}) nil)]
    (try
      (let [v (binding [*current-thread* id] ((:fn item) yield-fn))]
        (-settle! reply {:status :done :value v}))
      (catch :default e
        (-settle! reply {:status :err :error e})
        (swap! -registry update-in [:threads id :errors]
               (fn [es] (conj (or es []) e)))))))

(defn- -take-item! [id]
  (let [claimed (vs.core/atom nil)]
    (swap! -registry
           (fn [m]
             (let [q (get-in m [:threads id :queue])]
               (if (seq q)
                 (do (reset! claimed (first q))
                     (assoc-in m [:threads id :queue] (vec (rest q))))
                 m))))
    @claimed))

(defn- -enqueue! [id item]
  (-ensure-thread! id)
  (if (thread/mesh-active?)
    (swap! -registry update-in [:threads id :queue] (fn [q] (conj (or q []) item)))
    ;; serial leg: no other thread exists — run it here, in the owner's name
    (-run-item! id item)))

(defn- -thread-loop [id]
  (binding [*current-thread* id]
    (loop [n 0]
      (let [item (-take-item! id)]
        (if item
          (-run-item! id item)
          (Thread/sleep 2)))
      (when (zero? (mod n 25))
        (swap! -registry update-in [:threads id :heartbeat] (fn [h] (inc (or h 0)))))
      (recur (inc n)))))

(defn- -ensure-loop! [id]
  ;; Claim the loop with a unique token inside one swap!: the claim that commits is the one
  ;; whose token the record then holds, so two racing spawns post exactly one loop.
  (when (and (thread/mesh-active?) (not= id :core))
    (let [tok (keyword (str "loop-" (swap! -id-counter inc)))]
      (swap! -registry (fn [m]
                         (if (get-in m [:threads id :loop-claimed])
                           m
                           (assoc-in m [:threads id :loop-claimed] tok))))
      (when (= tok (get-in @-registry [:threads id :loop-claimed]))
        (let [fut (thread/thread-future (fn [] (-thread-loop id)))]
          (swap! -registry assoc-in [:threads id :loop] fut))))))

;; ── waiting: a reply's deref, and :core's helping pump ───────────────

(defn- -pump-core! []
  (when (= *current-thread* :core)
    (loop []
      (when-let [item (-take-item! :core)]
        (-run-item! :core item)
        (recur)))))

(defn- -wait-reply [id reply]
  ;; pump-then-check, every turn: work queued to :core before this wait began is delivered
  ;; by the wait itself, deterministically, not by a later one
  (loop [hb (-now-heartbeat id) still 0]
    (-pump-core!)
    (let [s @reply]
      (cond
        (= (:status s) :done) (:value s)
        (= (:status s) :err) (throw (:error s))
        :else (do (Thread/sleep 5)
                  (let [hb2 (-now-heartbeat id)
                        still2 (if (= hb2 hb) (+ still 5) 0)]
                    (if (and (not= id :core) (> still2 60000))
                      (throw (vs.core/prog-h-throwable
                              "java.lang.IllegalStateException"
                              (str "cljs-thread: thread " id
                                   " stopped answering (its loop task died)")))
                      (recur hb2 still2))))))))

;; ── atoms: named, and watch routing ──────────────────────────────────

(defn- -dispatch-watches! [a old new]
  ;; runs on the WRITER's thread, inside the native write: same-owner watches inline (their
  ;; thread is this one), the rest enqueued to their owners' mailboxes
  (let [cid (vs.core/atom-ext-cid a)
        ws (get-in @-registry [:atoms cid :watches])]
    (doseq [w ws]
      (let [wf (:fn w) k (:key w) owner (:owner w)]
        (if (= owner *current-thread*)
          (wf k a old new)
          (-enqueue! owner {:fn (fn [_yield] (wf k a old new)) :kind :watch :reply nil}))))))

(defn- -ensure-dispatcher! [a]
  (let [cid (vs.core/atom-ext-cid a)]
    (when-not (get-in @-registry [:atoms cid :dispatcher?])
      (swap! -registry assoc-in [:atoms cid :dispatcher?] true)
      (vs.core/add-watch a ::ct-dispatch
                         (fn [_k atm old new] (-dispatch-watches! atm old new))))))

(defn atom
  "A shared atom. (atom v): a plain atom (watch routing still applies when its watches are
   registered through this namespace). (atom name v): the atom registered under name — the
   same atom in every thread; the first creation wins, later ones answer the existing atom
   and their initial value is not applied."
  ([v] (vs.core/atom v))
  ([nm v]
   (let [existing (get-in @-registry [:names nm])]
     (if existing
       (do (-ensure-dispatcher! existing) existing)
       (do (swap! -registry (fn [m]
                              (if (get-in m [:names nm])
                                m
                                (assoc-in m [:names nm] (vs.core/atom v)))))
           (let [a (get-in @-registry [:names nm])]
             (-ensure-dispatcher! a)
             a))))))

(defn add-watch
  "Register watch fn f under key on atom a, owned by the logical thread in force here: f is
   called (f key a old new) ON THE OWNING THREAD at each write. Returns a."
  [a k f]
  (-ensure-dispatcher! a)
  (let [cid (vs.core/atom-ext-cid a)
        entry {:key k :fn f :owner *current-thread*}]
    (swap! -registry update-in [:atoms cid :watches]
           (fn [ws] (conj (vec (remove (fn [w] (= (:key w) k)) ws)) entry))))
  a)

(defn remove-watch
  "Drop the watch under key from atom a (this namespace's registration). Returns a."
  [a k]
  (let [cid (vs.core/atom-ext-cid a)]
    (swap! -registry update-in [:atoms cid :watches]
           (fn [ws] (vec (remove (fn [w] (= (:key w) k)) ws)))))
  a)

;; ── spawn / in (the runtime halves; the macros are below) ────────────

(defn- -thread-id-of [target]
  (cond
    (keyword? target) target
    (map? target) (let [id (:id target)]
                    (if (keyword? id)
                      id
                      (throw (vs.core/prog-h-throwable
                              "java.lang.ClassCastException"
                              (str "cljs-thread: unsupported in target " (pr-str target))))))
    :else (throw (vs.core/prog-h-throwable
                  "java.lang.ClassCastException"
                  (str "cljs-thread: unsupported in target " (pr-str target))))))

(defn -spawn [opts f]
  (let [id (or (:id opts) (-gen-id))
        boot-reply (when f (vs.core/atom {:status :pending}))]
    (-ensure-thread! id true)
    (when f
      (-enqueue! id {:fn f :kind :boot :reply boot-reply}))
    (-ensure-loop! id)
    {:id id :vs-type "cljs.thread/Thread"
     :vs-deref (fn [] (if boot-reply (-wait-reply id boot-reply) id))}))

(defn -in [target f _opts]
  (let [id (-thread-id-of target)]
    (cond
      (= id :pool)
      (thread/thread-future (fn [] (f (fn [_] nil))))

      (= id :core)
      (let [reply (vs.core/atom {:status :pending})]
        (-enqueue! :core {:fn f :kind :call :reply reply})
        {:id :core :vs-type "cljs.thread/In"
         :vs-deref (fn [] (-wait-reply :core reply))})

      :else
      (if (get-in @-registry [:threads id :spawned?])
        (let [reply (vs.core/atom {:status :pending})]
          (-enqueue! id {:fn f :kind :call :reply reply})
          {:id id :vs-type "cljs.thread/In"
           :vs-deref (fn [] (-wait-reply id reply))})
        (throw (vs.core/prog-h-throwable
                "java.lang.IllegalArgumentException"
                (str "cljs-thread: unknown target " id " (spawn it first)")))))))

;; ── the boot entry ───────────────────────────────────────────────────
;; cljs-thread's page calls cljs_thread.main(app-fn); the VS page's counterpart calls the
;; program's own exported main, and this is the in-program half: register f as the :core
;; boot fn and, on the main thread, run it there (:core IS this thread). Off the main
;; thread, f is queued to :core and runs at its next wait. Unlike cljs-thread's init!, no
;; fixed topology is spawned: the mesh host owns worker counts, and named threads spawn on
;; demand.

(defn main
  ([f] (main f {}))
  ([f _opts]
   (swap! -registry assoc :main f)
   (if (= *current-thread* :core)
     (f)
     (do (-enqueue! :core {:fn (fn [_yield] (f)) :kind :call :reply nil})
         nil))))

(defn init!
  "cljs-thread's init! arities, minus the topology: (init!), (init! main-fn),
   (init! config-map), (init! main-fn config-map). Config is accepted and not applied —
   VS named threads spawn on demand and the mesh host owns the worker count."
  ([] nil)
  ([f-or-opts] (if (fn? f-or-opts) (main f-or-opts) nil))
  ([f opts] (main f opts)))

(defn sleep
  "Sleep ms on this thread (cljs-thread.core/sleep)."
  [ms] (Thread/sleep ms))

;; ── the macros ───────────────────────────────────────────────────────
;; cljs-thread's argument grammar (its macro-impl/parse-in), verbatim in shape:
;;   [conveyer {opts} body…] | [conveyer body…] | [{opts} body…] | [body…]
;; and for spawn, a leading QUALIFIED keyword is the {:id …} shorthand.
;; The parse runs at macro time, so it is a plain defn the macros call.

(defn -parse-args [xs]
  (let [f (first xs) s (second xs)
        parsed (cond
                 (and (keyword? f) (namespace f)) [[] {:id f} (vec (rest xs))]
                 (and (vector? f) (map? s)) [f s (vec (rest (rest xs)))]
                 (vector? f) [f {} (vec (rest xs))]
                 (map? f) [[] f (vec (rest xs))]
                 :else [[] {} (vec xs)])
        conveyer (first parsed)]
    ;; a leading vector is the conveyer, never a body (cljs-thread's grammar rule): its
    ;; elements are local names. Anything else there is a body written in the wrong place —
    ;; refuse it at expansion instead of silently dropping it.
    (when (and (seq conveyer) (not (every? symbol? conveyer)))
      (throw (ex-info (str "cljs-thread: the conveyer must be a vector of local names, got "
                           (pr-str conveyer)
                           " — a value in first position is not a body; write (future [] "
                           (pr-str f) ") to return it")
                      {:cljs-thread/conveyer conveyer})))
    parsed))

(defmacro future
  "Run the body on the future pool; the answer is a future whose deref blocks for the
   body's value. Grammar: (future body…), (future [conveyed…] body…),
   (future [conveyed…] {opts} body…), (future {opts} body…). A single map is a body,
   not options (cljs-thread's own special case)."
  [& xs]
  (let [[_conveyer _opts body] (if (and (= 1 (count xs)) (map? (first xs)))
                                 [[] {} xs]
                                 (-parse-args xs))]
    `(vs.base.thread/thread-future (fn [] ~@body))))

(defmacro in
  "Run the body on the target thread; the answer is a derefable handle whose deref blocks
   for the body's value. Grammar: (in target body…), (in target [conveyed…] body…),
   (in target [conveyed…] {opts} body…). The body may call (yield v) to answer early."
  [target & xs]
  (let [[_conveyer opts body] (-parse-args xs)]
    `(cljs-thread.core/-in ~target (fn [~'yield] ~@body) ~opts)))

(defmacro spawn
  "Create the named thread and run the body on it as its boot item; the answer is the
   thread handle (its deref answers the body's value). Grammar: (spawn ::name body…),
   (spawn {opts} body…), (spawn [conveyed…] body…), (spawn body…). The body may call
   (yield v) to answer the handle's deref early; the thread lives on."
  [& xs]
  (let [[_conveyer opts body] (-parse-args xs)]
    (if (seq body)
      `(cljs-thread.core/-spawn ~opts (fn [~'yield] ~@body))
      `(cljs-thread.core/-spawn ~opts nil))))
