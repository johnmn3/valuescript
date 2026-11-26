(ns vs.thread
  "vs.thread — threads, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1, row A1):

   eve.thread's executor service — futures and promises, pmap / pcalls / pvalues, the pools (fixed, single, cached,
   per-task, scheduled), the executor protocol (submit, invoke-all, invoke-any, shutdown!, await-termination …), tasks
   that cross heaps (deftask, tfn, defconveyed), with-pool and =>> — written once in eve and run here over eve's VS
   thread host, which is built on the mesh, vs.base.thread; and every name vs.thread offered before (thread-future,
   thread-join, thread-pmap, thread-pcalls, the pool's configuration, the mesh's own calls, worker-id …), served by
   that base. A program names vs.thread (and its sub-namespaces vs.thread.pool, .server, .net, .domain, .probe, as
   eve.thread's), never vs.base.thread or eve.thread.

   The base's names are called through its vars (a fn here per name), not captured: the link repoints the mesh's own
   defs (kernel/wasm/boot.vs, the mesh rows) and a call here reaches what it repointed."
  (:refer-clojure :exclude [future future-call promise deliver pmap pcalls pvalues realized? future-cancel
                            future-cancelled? future-done? future? deref])
  (:require [vs.base.thread :as b]
            [eve.thread :as t]))

;; ── eve.thread: the executor service ─────────────────────────────────────────────────────────────────────────────
;; futures and promises
(def future-call t/future-call)
(def promise t/promise)
(def deliver t/deliver)
(def realized? t/realized?)
(def future-done? t/future-done?)
(def future-cancel t/future-cancel)
(def future-cancelled? t/future-cancelled?)
(def future? t/future?)
(def deref-within t/deref-within)
(def descriptor-of t/descriptor-of)
(def deref t/deref)
;; parallel map
(def pmap t/pmap)
(def pcalls t/pcalls)
;; pools
(def fixed-pool t/fixed-pool)
(def single-pool t/single-pool)
(def cached-pool t/cached-pool)
(def per-task-pool t/per-task-pool)
(def scheduled-pool t/scheduled-pool)
(def schedule! t/schedule!)
(def schedule-at-fixed-rate! t/schedule-at-fixed-rate!)
(def schedule-with-fixed-delay! t/schedule-with-fixed-delay!)
(def default-pool t/default-pool)
(def shutdown-default-pools! t/shutdown-default-pools!)
(def current-pool t/current-pool)
(def pool-name t/pool-name)
(def pool-descriptor t/pool-descriptor)
(def registry t/registry)
;; the executor protocol
(def submit t/submit)
(def invoke-all t/invoke-all)
(def invoke-any t/invoke-any)
(def shutdown! t/shutdown!)
(def shutdown-now! t/shutdown-now!)
(def await-termination t/await-termination)
(def shutdown? t/shutdown?)
(def terminated? t/terminated?)
;; code identity
(def register-task! t/register-task!)
(def task-fn t/task-fn)
(def attempt t/attempt)

;; the macros: eve.thread's, expanded where they are written (with-pool binds the eve.thread/*pool* eve's engine reads)
(defmacro with-pool "body with eve.thread/*pool* bound to p" [p & body] `(eve.thread/with-pool ~p ~@body))
(defmacro deftask "defn, registered as a task that may cross a heap by name" [name & fdecl] `(eve.thread/deftask ~name ~@fdecl))
(defmacro defconveyed "a dynamic var conveyed to a task as a value" [name init] `(eve.thread/defconveyed ~name ~init))
(defmacro tfn "a fn that travels to another heap as its form and its locals' values" [params & body] `(eve.thread/tfn ~params ~@body))
(defmacro future "body on *pool* (else the :io pool)" [& body] `(eve.thread/future ~@body))
(defmacro pvalues "each expression on *pool* (else the :compute pool), semi-lazily" [& exprs] `(eve.thread/pvalues ~@exprs))
(defmacro =>> "eve.thread's =>> over the pools" [& forms] `(eve.thread/=>> ~@forms))

;; ── what vs.thread offered before, served by the mesh (vs.base.thread) ───────────────────────────────────────────
(def pool-state b/pool-state)
(def pool-config b/pool-config)
(defn thread-pmap-sync ([f coll] (b/thread-pmap-sync f coll)) ([f coll combiner] (b/thread-pmap-sync f coll combiner)))
(defn pool-closed? [] (b/pool-closed?))
(defn thread-future ([f] (b/thread-future f)) ([f a] (b/thread-future f a)) ([f a c] (b/thread-future f a c)))
(defn join-settled [c] (b/join-settled c))
(defn join-slot [fut slot] (b/join-slot fut slot))
(defn thread-join [fut] (b/thread-join fut))
(defn thread-worker-loop [] (b/thread-worker-loop))
(defn thread-worker? [] (b/thread-worker?))
(defn available-processors [] (b/available-processors))
(defn thread-pcalls [& fns] (apply b/thread-pcalls fns))
(defn thread-shutdown [] (b/thread-shutdown))
(defn thread-configure-pool [opts] (b/thread-configure-pool opts))
(defn thread-pool-config [] (b/thread-pool-config))
(defn thread-warm-pool! ([] (b/thread-warm-pool!)) ([n] (b/thread-warm-pool! n)))
(defn thread-pmap [f coll] (b/thread-pmap f coll))
(defn thread-pmap-chunked [f coll chunk-size] (b/thread-pmap-chunked f coll chunk-size))
(defn mesh-active? [] (b/mesh-active?))
(defn mesh-pool-size [] (b/mesh-pool-size))
(defn mesh-spawn [f] (b/mesh-spawn f))
(defn mesh-await [slot ms] (b/mesh-await slot ms))
(defn mesh-result [slot] (b/mesh-result slot))
(defn mesh-claim [slot st] (b/mesh-claim slot st))
(defn mesh-rethrow [p] (b/mesh-rethrow p))
(defn worker-id [] (b/worker-id))
