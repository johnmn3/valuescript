(ns vs.nexus
  "vs.nexus — Christian Johansen's nexus (no.cjohansen/nexus 2026.08.1, nexus.core) in .vs (CLJSJ Phase 4;
   docs/webview-rewrite/phase-2-nexus.md): data-driven action dispatch. Actions are data — [kind arg …] — that pure
   action fns expand, against the state the system yields, into more actions or effects; effects run against the
   system, through interceptors (before / after, on dispatch, action and effect), with placeholders interpolated from
   the dispatch data. dispatch answers {:results [{:effect :res} …] :errors [{:phase :err …} …]}.

   The port keeps nexus.core's algorithm and its answers. One widening, for the apps this repo already has (Veil's app
   layer, src/veil/app.vs): a config key may be the keyword :nexus/actions or the string \"nexus/actions\" — the same
   for system->state, system+dispatch-data->state, effects, expansions, placeholders, interceptors, on-error — and an
   action's kind may be a keyword or a string (\"action/save\"). Placeholders, actions and effects are called as
   ClojureScript calls them — JavaScript functions: a parameter no argument fills is nil (call-js, in vs.cljs)." {:vs/lang true}
  (:require [clojure.walk :as walk]
            [vs.cljs :as j]))

(defn conjv [coll x] (conj (if (nil? coll) [] coll) x))

(defn cfg
  "the nexus config entry `k` (a name such as \"actions\"), read under :nexus/<k> or \"nexus/<k>\""
  [nexus k]
  (let [v (get nexus (keyword "nexus" k))]
    (if (nil? v) (get nexus (str "nexus/" k)) v)))

(defn action? [data]
  (and (vector? data) (or (keyword? (first data)) (string? (first data)))))

(defn actions? [data]
  (and (sequential? data) (every? action? data)))

(defn log-error [nexus ctx error]
  (let [on-error (cfg nexus "on-error")]
    (when on-error
      (try (on-error (dissoc ctx :stack :queue) error)
           (catch :default _ nil))))
  error)

(defn try-f
  "ctx through f; a throw is recorded under :errors (data merged with :err and the trace) and ctx kept"
  ([ctx f] (try-f ctx f nil))
  ([ctx f data]
   (try
     (if (ifn? f) (f ctx) ctx)
     (catch :default e
       (update ctx :errors conjv
               (log-error (:nexus ctx) ctx (assoc data :err e :trace (:trace ctx))))))))

(defn run-interceptors
  "runs `interceptors` over ctx: each one's `before` fn in order (a queue), then each one's `after` fn in reverse (a
   stack); [before after k] the phase keys and the ctx key a phase record copies"
  [ctx interceptors phase-keys]
  (let [before (nth phase-keys 0) after (nth phase-keys 1) k (nth phase-keys 2 nil)
        invoke (fn [f state phase interceptor]
                 (try-f state f
                        (into (if k {:phase phase k (get ctx k)} {:phase phase})
                              (select-keys interceptor [:id]))))]
    (loop [state (assoc ctx :queue (seq interceptors) :stack ())]
      (cond
        (:queue state)
          (let [interceptor (first (:queue state))
                state (-> (update state :queue next)
                          (update :stack conj interceptor))]
            (recur (invoke (get interceptor before) state (or (:phase interceptor) before) interceptor)))
        (seq (:stack state))
          (let [interceptor (first (:stack state))
                state (update state :stack rest)]
            (recur (invoke (get interceptor after) state after interceptor)))
        :else (assoc state :stack nil)))))

(defn interpolate-walk [placeholders interpolations dispatch-data x]
  (if (:nexus/skip-interpolation (meta x))
    x
    (let [x' (if (coll? x)
               (walk/walk (fn [y] (interpolate-walk placeholders interpolations dispatch-data y)) identity x)
               x)
          f (when (vector? x') (get placeholders (first x')))]
      (if f
        (let [resolution (j/call-js f (into [dispatch-data] (next x')))]
          (swap! interpolations conj {:placeholder x' :resolution resolution})
          resolution)
        x'))))

(defn interpolate-1 [nexus dispatch-data action]
  (let [interpolations (atom [])
        interpolated (interpolate-walk (cfg nexus "placeholders") interpolations dispatch-data action)]
    (if (not= interpolated action)
      (with-meta interpolated {:nexus/action action :nexus/interpolations @interpolations})
      interpolated)))

(defn interpolate
  "`actions` with every form a registered placeholder matches replaced by its fn's answer for `dispatch-data`"
  [nexus dispatch-data actions]
  (mapv (fn [a] (interpolate-1 nexus dispatch-data a)) actions))

(defn expand-actions
  "expands `actions` with the action fns in `nexus` against `state` until only effects remain: {:effects :errors}"
  ([nexus state actions] (expand-actions nexus state actions nil))
  ([nexus state actions dispatch-data]
   (loop [ctx {} actions actions trace []]
     (if (empty? actions)
       ctx
       (let [action (interpolate-1 nexus dispatch-data (first actions))
             kind (first action)
             next-actions (next actions)
             f (or (get (cfg nexus "expansions") kind) (get (cfg nexus "actions") kind))]
         (if f
           (let [r (try [(j/call-js f (into [state] (next action))) nil] (catch :default e [nil e]))
                 expanded (nth r 0) err (nth r 1)]
             (cond
               err (recur (update ctx :errors conjv {:action action :phase :expand-action :err err
                                                     :trace (conj trace action)})
                          next-actions trace)
               (nil? expanded) (recur ctx next-actions trace)
               (not (actions? expanded))
                 (recur (update ctx :errors conjv
                                {:action action :phase :expand-action
                                 :err (ex-info (str kind " should expand to a collection of actions") {:res expanded})})
                        next-actions trace)
               :else (recur ctx (vec (concat expanded next-actions)) (conj trace action))))
           (recur (update ctx :effects conjv action) next-actions trace)))))))

(defn get-state [nexus ctx]
  (let [f2 (cfg nexus "system+dispatch-data->state")
        f1 (cfg nexus "system->state")]
    (or (when f2 (f2 (:system ctx) (:dispatch-data ctx)))
        (when f1 (f1 (:system ctx))))))

(defn reset-ctx-nesting [from ctx]
  (assoc ctx :queue (:queue from) :stack (:stack from) :trace (:trace from)))

(declare dispatch-actions)

(defn expand-and-dispatch-action [nexus dispatch! ctx action-f action]
  (try-f ctx
    (fn [ctx]
      (let [actions (j/call-js action-f (into [(:state ctx)] (next action)))]
        (cond
          (empty? actions) (assoc ctx :actions [])
          (not (actions? actions))
            (update ctx :errors conjv
                    (log-error nexus ctx
                               {:action action :phase :expand-action :trace (:trace ctx)
                                :err (ex-info (str (first action) " should expand to a collection of actions")
                                              {:res actions :action action})}))
          :else (dispatch-actions nexus dispatch! (assoc ctx :actions actions)))))
    {:action action :phase :expand-action}))

(defn ->execute-ctx [ctx]
  (update ctx :dispatch
          (fn [dispatch]
            (fn [actions & more]
              (-> (dispatch actions (first more) (dissoc ctx :action :actions :effect :stack :queue))
                  (select-keys [:results :errors]))))))

(defn execute-effect [nexus dispatch! ctx effect-f effect]
  (-> (assoc ctx :dispatch dispatch! :effect effect)
      (run-interceptors
        (conj (vec (cfg nexus "interceptors"))
              {:phase :execute-effect
               :before-effect
               (fn [ctx*]
                 (let [result (j/call-js effect-f (into [(->execute-ctx ctx*) (:system ctx*)] (next (:effect ctx*))))]
                   (-> (assoc ctx* :res result :state (get-state nexus ctx*))
                       (update :results conjv {:effect (:effect ctx*) :res result}))))})
        [:before-effect :after-effect :effect])
      (dissoc :effect :res)))

(defn dispatch-action [nexus dispatch! ctx action]
  (run-interceptors (update (assoc ctx :action action) :trace conjv action)
    (conj (vec (cfg nexus "interceptors"))
          {:phase :expand-action
           :before-action
           (fn [ctx*]
             (let [action (interpolate-1 nexus (:dispatch-data ctx*) (:action ctx*))
                   action-k (first action)
                   action-f (get (cfg nexus "expansions") action-k)
                   effect-f (get (cfg nexus "effects") action-k)]
               (cond
                 action-f (-> (reset-ctx-nesting ctx* (expand-and-dispatch-action nexus dispatch! ctx* action-f action))
                              (assoc :action action))
                 effect-f (reset-ctx-nesting ctx* (execute-effect nexus dispatch! ctx* effect-f action))
                 :else (update ctx* :errors conjv
                               (log-error nexus ctx*
                                          {:phase :execute-effect :effect-k action-k
                                           :err (ex-info (str "No effect handler for " action-k)
                                                         {:available-effects (keys (cfg nexus "effects"))})})))))})
    [:before-action :after-action :action]))

(defn dispatch-actions [nexus dispatch! ctx]
  (let [queue (:queue ctx) stack (:stack ctx)]
    (-> (reduce (fn [c action] (dispatch-action nexus dispatch! c action))
                (assoc ctx :state (get-state nexus ctx))
                (:actions ctx))
        (assoc :queue queue :stack stack))))

(defn dispatch
  "dispatches `actions` (a collection of [kind arg …]) through `nexus` against `system`, with `dispatch-data` (the
   event data placeholders read): {:results [{:effect :res} …] :errors [{:phase :err …} …]} (absent keys: none)"
  [nexus system dispatch-data actions]
  (let [nexus (assoc nexus :nexus/expansions (or (cfg nexus "expansions") (cfg nexus "actions"))
                           :nexus/interceptors (vec (cfg nexus "interceptors")))
        ;; dispatch! names itself through a cell, not as (fn dispatch! [actions & more] …): a NAMED variadic fn that
        ;; closes over a local traps here (MEASURED, main's builder too: (defn g [a] (let [h (fn hh [xs & more] (conj
        ;; xs a))] (h [1]))) — wasm unreachable)
        self (volatile! nil)
        dispatch! (fn [actions & more]
                    (let [disp-data (first more)
                          parent-ctx (second more)
                          handler {:phase :action-dispatch
                                   :before-dispatch (fn [ctx] (dispatch-actions nexus (deref self) ctx))}]
                      (run-interceptors (assoc parent-ctx :nexus nexus :system system
                                               :dispatch-data (merge dispatch-data disp-data) :actions actions)
                                        (conj (cfg nexus "interceptors") handler)
                                        [:before-dispatch :after-dispatch])))
        _ (vreset! self dispatch!)]
    (when (cfg nexus "expansions")
      (assert (or (ifn? (cfg nexus "system->state")) (ifn? (cfg nexus "system+dispatch-data->state")))
              "Either :nexus/system+dispatch-data->state or :nexus/system->state must be a function"))
    (dissoc (dispatch! actions) :nexus :system :state :trace :queue :stack :dispatch :dispatch-data :action :actions)))
