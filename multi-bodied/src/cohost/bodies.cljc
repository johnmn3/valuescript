(ns cohost.bodies
  "Multi-bodied cohost, v0: cross-body calls over shared Eve atoms.

   Every body is a cohost seat in its own process over one shared
   Eve domain (the plan, docs/clojure-runtime/MULTI-BODY-PLAN.md).
   A cross-body call is an Eve value in a shared atom and an Eve
   value back — no marshaling: a value one body writes is already
   readable by the others, which is the shared-data-model premise.

   The atoms are cohost.atom layer atoms of the :disk tier, named
   under one mailbox domain path:

     <dir>/bodies        a persistent Eve domain (its own base path)
       cohost.bodies/inbox-<body>    a vector of request maps
       cohost.bodies/replies         a map {id reply}

   A request is {:id <string> :from <body-kw> :form <string>
   :ns <symbol or nil>}. A reply is {:value v} or {:error
   {:message <string> :class <string>}} — v must be
   Eve-representable; a result Eve cannot hold is refused loudly
   as an :unrepresentable error, never approximated.

   The caller conj's the request onto the callee's inbox and polls
   the replies atom; the callee's serve loop evaluates the form
   text in its own runtime (its own stock clojure/core.clj — the
   semantics are the seat's, measured by cohost's battery as
   always) and assoc's the reply. Bodies are addressed by the keys
   cohost and Eve already use: :jvm :lpy :lg :vs.

   The one-thread binding (docs/clojure-runtime/multi-bodied/
   TOPOLOGY.md) shares this data plane unchanged — the same
   inbox/reply atoms and request/reply shapes — and changes only
   the wait discipline: a cross-body call is call-async (post +
   ticket) plus await (pump-injected, turn-count deadline), and a
   body serves by registering a serve-turn with the embedding
   program's pump, which is the only loop. call and serve-loop!
   remain the process binding's forms.

   v0 is deliberately small: one portable implementation, an
   injected sleep fn (each seat's own), no watchers, no ordering
   promise beyond Eve's per-atom CAS order. The v1 shape — the
   reader-conditional resolver lowering another body's branch to a
   call — is Phase 3 and changes nothing here."
  (:require [cohost.adapter :as host]
            [cohost.atom :as atom-layer]))

(def ^:private inbox-name (fn [body] (str "cohost.bodies/inbox-" (name body))))
(def ^:private replies-name "cohost.bodies/replies")

(defn mailbox-atoms
  "The shared mailbox atoms over the mailbox domain at dir (a
   persistent-atom-domain base path; the domain is <dir>/bodies).
   my-body is this body's key. Returns {:inboxes {body layer-atom}
   :replies layer-atom} for the given peer set — every body opens
   the same names, so the atoms are the same atoms."
  [dir bodies]
  (let [path (str dir "/bodies")
        mk (fn [nm init]
             (atom-layer/make-atom
              init
              {:meta {:eve/kind :disk :eve/path path :eve/name nm}}))]
    {:inboxes (into {} (map (fn [b] [b (mk (inbox-name b) [])]) bodies))
     :replies (mk replies-name {})}))

(defonce ^:private id-counter (atom 0))

(defn- new-id [from]
  (str (name from) "-" (swap! id-counter inc) "-" (rand-int 1000000000)))

(defn- post-request!
  "Steps 1–2 of call, factored out verbatim: mint the id, conj
   the request onto to's inbox Eve atom, return the id. The
   request map is the one call has always built: {:id :from
   :form :ns} plus :cid/:var/:args when supplied."
  [{:keys [inboxes]} from to {:keys [form ns cid var args]}]
  (let [id (new-id from)
        inbox (get inboxes to)]
    (assert inbox (str "cohost.bodies/call: no inbox for body " to))
    (atom-layer/swap-atom! inbox conj (cond-> {:id id :from from
                                               :form form :ns ns}
                                        cid (assoc :cid cid)
                                        var (assoc :var var)
                                        args (assoc :args args)))
    id))

(defn- reply-or-throw
  "The reply verdict shared by call and await: given the replies
   map and a call id, return ::pending, the reply's value, or
   throw the exact ex-info shapes call throws today."
  [replies id to]
  (if-let [r (get replies id)]
    (if (:error r)
      (throw (ex-info (str "cohost.bodies: body " to " error: "
                           (get-in r [:error :message]))
                      {:body-error r :body to :id id}))
      (:value r))
    ::pending))

(defn call-async
  "Post a request to body `to` and return a ticket immediately —
   the one-thread half of call (TOPOLOGY D-T1: a cross-body call
   is post + ticket). request is a map {:form text :ns sym} or
   {:cid sym :args […]} / {:var sym :args […]} — the shapes
   call builds today. The ticket is a plain value in the
   caller's hands: it mints no atom, writes no Eve state, and
   is awaited with await. The replies atom is the ticket's
   backing store, keyed by the id the ticket carries."
  [mailbox from to request]
  {:cohost.bodies/ticket true
   :id (post-request! mailbox from to request)
   :to to})

(defn await
  "Pump until ticket's reply lands and return its value — the
   one-thread await (TOPOLOGY D-T1/D-T4). pump is the embedding
   program's one-turn fn: each call runs one scheduler turn,
   which serves every registered body — including this body's
   own inbox, so a callee's callback into the caller composes
   instead of deadlocking (D-T4). The deadline is a turn count
   (:timeout-turns, default 1200 — call's 60000 ms / 50 ms poll
   budget in turns), never a wall clock (D-T7). Throws the same
   ex-info shapes as call: {:body-error …} on a body error,
   {:body-timeout true …} past the deadline. No Eve pin is live
   at any pump call: the replies deref completes before pump is
   invoked."
  [{:keys [replies]} ticket {:keys [pump timeout-turns]
                              :or {timeout-turns 1200}}]
  (loop [n 0]
    (let [v (reply-or-throw (atom-layer/deref-atom replies)
                            (:id ticket) (:to ticket))]
      (if (not= ::pending v)
        v
        (if (>= n timeout-turns)
          (throw (ex-info (str "cohost.bodies: timeout waiting for body " (:to ticket))
                          {:body-timeout true :body (:to ticket) :id (:id ticket)}))
          (do (pump) (recur (inc n))))))))

(defn call
  "Ask body `to` to evaluate form-text (a string holding one form)
   in namespace ns-sym (or its current one when nil) and return the
   Eve value it replies with. Throws ex-info {:body-error reply}
   on a body error, {:body-timeout true} past timeout-ms. sleep is
   the seat's (fn [ms]); the timeout is a poll count
   (timeout-ms / poll-ms), not a wall clock — every seat's clock
   is its own. The one-thread form of this call is call-async +
   await."
  [mailbox from to form-text
   {:keys [ns timeout-ms sleep poll-ms cid var args]
    :or {timeout-ms 60000 poll-ms 50}}]
  (let [id (post-request! mailbox from to {:form form-text :ns ns
                                           :cid cid :var var :args args})
        max-polls (quot timeout-ms poll-ms)]
    (loop [n 0]
      (let [v (reply-or-throw (atom-layer/deref-atom (:replies mailbox)) id to)]
        (if (not= ::pending v)
          v
          (if (>= n max-polls)
            (throw (ex-info (str "cohost.bodies: timeout waiting for body " to)
                            {:body-timeout true :body to :id id}))
            (do (sleep poll-ms) (recur (inc n)))))))))

(defn- eval-request
  "Evaluate one request in this body's own runtime. A :cid or :var
   request applies an already-loaded var to :args: no read and no
   eval. A :form request is read and evaluated as the seat's stock
   Clojure (the T0 interpreter path). An :ns names a namespace that
   must already exist in this body. Errors are caught through
   cohost.adapter/try-all."
  [{:keys [form ns cid var args]}]
  (host/try-all
   (fn []
     (let [v (cond
               (or cid var)
               (apply (or (resolve (or cid var))
                          (throw (ex-info (str "no such var in this body: " (or cid var))
                                          {:var (or cid var)})))
                      (or args []))
               ns
               (binding [*ns* (or (find-ns ns)
                                  (throw (ex-info (str "no such namespace in this body: " ns)
                                                  {:ns ns})))]
                 (eval (read-string form)))
               :else (eval (read-string form)))]
       (if (atom-layer/root-representable? v)
         {:value v}
         {:error {:message "result is not Eve-representable; refused, not approximated"
                  :class "cohost.bodies/unrepresentable"}})))
   (fn [e]
     {:error {:message (host/error-message e)
              :class (str (type e))}})))

(defn serve-once!
  "Process every unprocessed request in my inbox, writing replies.
   State (the processed-id set) rides in the serve state atom the
   caller keeps — pass the same state across calls. Returns the
   number of requests processed by this call."
  [{:keys [inboxes replies]} my-body state]
  (let [inbox (get inboxes my-body)
        processed (:processed @state)
        pending (filterv (fn [r] (not (contains? processed (:id r))))
                         (atom-layer/deref-atom inbox))]
    (doseq [r pending]
      (let [reply (eval-request r)]
        (atom-layer/swap-atom! replies assoc (:id r) reply)
        (swap! state update :processed conj (:id r))))
    (count pending)))

(defn serve-turn
  "One pump turn for my-body: a zero-arg fn that runs one
   serve-once! pass over mailbox with a serve state this fn
   creates and keeps. Hand the returned fn to the embedding
   program's pump; the pump is the only loop in the one-thread
   binding (TOPOLOGY D-T1)."
  [mailbox my-body]
  (let [state (atom {:processed #{}})]
    (fn [] (serve-once! mailbox my-body state))))

(defn serve-loop!
  "Serve until the stop atom (a host atom) holds true. sleep is
   the seat's (fn [ms]); poll-ms between inbox checks."
  [mailbox my-body {:keys [sleep poll-ms] :or {poll-ms 50}} stop]
  (let [state (atom {:processed #{}})]
    (while (not @stop)
      (serve-once! mailbox my-body state)
      (sleep poll-ms))
    state))
