(ns vs.thread.api
  "vs.thread.api — eve's executor service on ValueScript (eve.thread: futures, promises, pmap / pcalls / pvalues, the
   pools, the executor protocol, tasks that cross heaps, =>>), over eve.thread-host's VS adapter. A face: eve's own
   implementation, its public surface as a vs.* namespace (INSPECT-SIMULATOR-PLAN U1, the thread row).

   Why not vs.thread itself: vs.thread is the mesh — the substrate core, the kernel and eve's VS thread host
   (vendor/eve/adapters/thread/vs) are built on — so eve.thread sits ABOVE it, and its face beside it: vs.thread.api
   (this), vs.thread.pool. The macros expand into eve.thread's own (with-pool binds eve.thread/*pool*, which eve's
   engine reads), so a binding made here is the one eve sees."
  (:refer-clojure :exclude [future future-call promise deliver pmap pcalls pvalues realized? future-cancel
                            future-cancelled? future-done? future? deref])
  (:require [eve.thread :as t]))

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

;; the macros: eve.thread's, expanded where they are written
(defmacro with-pool "body with eve.thread/*pool* bound to p" [p & body] `(eve.thread/with-pool ~p ~@body))
(defmacro deftask "defn, registered as a task that may cross a heap by name" [name & fdecl] `(eve.thread/deftask ~name ~@fdecl))
(defmacro defconveyed "a dynamic var conveyed to a task as a value" [name init] `(eve.thread/defconveyed ~name ~init))
(defmacro tfn "a fn that travels to another heap as its form and its locals' values" [params & body] `(eve.thread/tfn ~params ~@body))
(defmacro future "body on *pool* (else the :io pool)" [& body] `(eve.thread/future ~@body))
(defmacro pvalues "each expression on *pool* (else the :compute pool), semi-lazily" [& exprs] `(eve.thread/pvalues ~@exprs))
(defmacro =>> "eve.thread's =>> over the pools" [& forms] `(eve.thread/=>> ~@forms))
