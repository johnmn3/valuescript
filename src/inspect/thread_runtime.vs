(ns inspect.thread-runtime
  "inspect.thread-runtime — one THREAD RUNTIME of `vs inspect`'s simulator (INSPECT-SIMULATOR-PLAN U4): an eve runtime
   attached to the simulator's thread domain over the network rung — the domain cell in the meta-atom of a rendezvous
   atom at the simulator's broker — serving a named pool with its threads (vs.thread.server, eve.thread.server's serve!).
   Clients anywhere submit registered tasks to the pool by name ('eve.thread.probe/who is always served: it answers
   which runtime and rung ran it), and whichever runtime claims one runs it. GET /health answers {role rid pool threads
   jobs atom}, CORS open, so the dashboard's network view maps it.

   HOW IT RUNS: as src/inspect/cf_sim.vs's child (SIM_PROGRAM=<this .wasm>, SIM_PORT its own port): the simulator owns the
   listener and hands each request in as an `http` event — the http family eve's VS http-server serves through — exactly
   as it runs the broker's Worker. N runtimes are N simulators' children, each with its own THREAD_RID and port.

   Environment: SIM_BROKER (the broker's endpoint, default http://127.0.0.1:9988), SIM_DOMAIN (the thread domain's
   broker domain, default sim), EVE_API_KEY (the broker's key), THREAD_RID (default t0), THREAD_POOL (default work),
   THREAD_THREADS (default 2)."
  (:require [vs.thread.server :as server]
            [vs.thread.probe]))

(defn- env [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))

(def runtime
  (server/serve! {:endpoint (env "SIM_BROKER" "http://127.0.0.1:9988")
                  :domain-id (env "SIM_DOMAIN" "sim")
                  :api-key (env "EVE_API_KEY" nil)
                  :rid (env "THREAD_RID" "t0")
                  :pool (keyword (env "THREAD_POOL" "work"))
                  :threads (parse-long (env "THREAD_THREADS" "2"))
                  :requires '[eve.thread.probe]}))

(println (str "thread-runtime: " (:rid runtime) " serving pool " (:pool runtime) " with " (:threads runtime) " threads"))
