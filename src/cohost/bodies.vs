(ns cohost.bodies
  "cohost.bodies on ValueScript: the VS side of the multi-bodied mailbox (multi-bodied/src/cohost/bodies.cljc, the
   portable original; docs/clojure-runtime/multi-bodied/TOPOLOGY.md). VS is the primary seat; a sister body (the
   TeaVM image, key :teavm) serves requests VS posts.

   The data plane is the original's, unchanged: a request is an Eve value conj'd onto the callee's inbox atom, a reply
   is assoc'd into the replies atom under the request's id — {:value v} or {:error {:message :class}}. Here the atoms
   are eve's own disk atoms reached through vs.eve-disk (the same files eve's JVM, Node, bb and TeaVM seats map), named
   as the sister's SAB hosting names them (cohost.atom-eve-sab disk-handle): program shard 1's domain,
   <root>/<dir>/prog-0001, atom \"<eve/name>@<eve/path>\" with eve/path <dir>/bodies. A body joins the domain or
   creates it (vs.eve-disk/join!), and a named atom is looked up or created holding nil; a nil inbox is the empty
   vector, a nil replies map the empty map (fnil), so it does not matter which body opens first.

   The control plane is the one-thread binding's (TOPOLOGY D-T1): call-async posts and returns a ticket; await polls
   the replies atom and calls the embedding program's pump between polls — a turn-count deadline, never a wall clock
   (D-T7). Under vs-eve-host (the process binding) the pump is a sleep; an embedder that co-hosts the sister passes
   its turn. Runs under vs-eve-host only (vs.eve-disk's mapped files)."
  (:refer-clojure :exclude [await])
  (:require [vs.base.atom :as ed]))

(defn- inbox-name [dir body] (str "cohost.bodies/inbox-" (name body) "@" dir "/bodies"))
(defn- replies-name [dir] (str "cohost.bodies/replies@" dir "/bodies"))

(defn mailbox-atoms
  "The mailbox atoms for the peer set `bodies` (keywords), over the hosting root `root` (a host path) and the
   hosting dir `dir` (the sister's :dir, e.g. \"mb\"): {:domain d :inboxes {body atom} :replies atom}."
  [root dir bodies]
  (let [d (ed/join! (str root "/" dir "/prog-0001"))]
    {:domain d
     :inboxes (into {} (map (fn [b] [b (ed/named-atom d (inbox-name dir b))]) bodies))
     :replies (ed/named-atom d (replies-name dir))}))

(def ^:private id-counter (atom 0))

(defn- new-id [from]
  (str (name from) "-" (swap! id-counter inc) "-" (rand-int 1000000000)))

(defn call-async
  "Post a request to body `to`; a ticket back at once. request: {:var sym :args [...]} or {:cid sym :args [...]} or
   {:form text :ns sym} — the original's shapes."
  [mailbox from to request]
  (let [inbox (get (:inboxes mailbox) to)
        id (new-id from)]
    (when (nil? inbox) (throw (ex-info (str "cohost.bodies/call: no inbox for body " to) {:body to})))
    (ed/update! inbox (fnil conj [])
                (merge {:id id :from from :form (:form request) :ns (:ns request)}
                       (select-keys request [:cid :var :args])))
    {:cohost.bodies/ticket true :id id :to to}))

(defn await
  "Poll until the ticket's reply lands and return its value; between polls call (pump). A {:error …} reply throws
   ex-info {:body-error reply}; past timeout-turns polls, ex-info {:body-timeout true}."
  [mailbox ticket pump timeout-turns]
  (loop [n 0]
    (let [r (get (ed/value (:replies mailbox)) (:id ticket))]
      (cond
        (some? r)
        (if (:error r)
          (throw (ex-info (str "cohost.bodies: body " (:to ticket) " error: " (get-in r [:error :message]))
                          {:body-error r :body (:to ticket) :id (:id ticket)}))
          (:value r))
        (>= n timeout-turns)
        (throw (ex-info (str "cohost.bodies: timeout waiting for body " (:to ticket))
                        {:body-timeout true :body (:to ticket) :id (:id ticket)}))
        :else (do (pump) (recur (inc n)))))))

;; ── the one-thread binding's pump (TOPOLOGY D-T1): the embedder's co-hosted bodies take one turn ─────────────────────
;; A request on the doorbell page the eve-mmap hosts announce (VS_EVE_DOORBELL; vs.mmap's protocol: claim the page 0 -> 3,
;; write the op, state 1, wait for 2, release 0), op 14 PUMP. Its server was the Python sister embedder (vs_host.py, removed
;; 2026-12-05: the sister now runs on TeaVM's C target under the native host, src/engine/sister-c); a PUMP server ran one
;; turn of the sister it instantiated in this program's process. Under a host that serves no PUMP (vs-eve-host answers
;; ENOSYS) the turn is a sleep — the process binding, where the sister runs on its own.

(def ^:private OP_PUMP 14)

(defn pump!
  "One turn of the co-hosted sister; the host's turn count back, or nil where the host has no co-hosted body."
  []
  (let [d (parse-long (System/getenv "VS_EVE_DOORBELL"))]
    (loop []
      (let [w (mmap/cas-i32! d 0 3)]
        (when (not= 0 w) (mmap/wait-i32 d w 0.05) (recur))))
    (mmap/store-i32! (+ d 4) OP_PUMP)
    (mmap/store-i32! (+ d 48) 0)
    (mmap/store-i32! d 1)
    (loop [] (when (not= 2 (mmap/load-i32 d)) (mmap/wait-i32 d 1 0.05) (recur)))
    (let [r (mmap/load-i32 (+ d 32)) n (mmap/i64 (+ d 40))]
      (mmap/store-i32! d 0)
      (if (= r 0) n (do (Thread/sleep 50) nil)))))
