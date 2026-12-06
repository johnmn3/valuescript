(ns ring.adapter.jetty
  "ring-jetty-adapter's namespace on a cohost seat with no Jetty: run-jetty serves the Ring handler through
   cohost.ring/run-server (the :http-serve leaf), the place cohost.ring's own docstring gives it. A program that
   requires ring.adapter.jetty — usermanager-example's web server component — runs unchanged; the port's dependency
   tree leaves out ring-jetty-adapter's jar, as a deps.edn exclusion would, so this namespace is the one found.

   Where Jetty itself runs (the TeaVM sister, docs/cohost-in-vs/K6-SCOPE.md §5) this namespace is not the one a
   program should get; until a VS program reaches the sister, it is. Labeled distances, each refused loudly rather
   than ignored: :ssl? / :ssl-port / :keystore (the leaf serves plain HTTP), :async? (a 3-arity handler), :websockets,
   :configurator / :thread-pool (Jetty objects). Accepted and ignored, as a server without them behaves: :join?
   (the leaf's server returns only when it stops; see the seat's leaf), :daemon?, :max-threads, :min-threads,
   :max-idle-time, :send-server-version?, :send-date-header?, :output-buffer-size, :request-header-size,
   :response-header-size."
  (:require [cohost.ring :as ring]))

(def ^:private refused
  [:ssl? :ssl-port :keystore :key-password :truststore :ssl-context :async? :websockets :configurator :thread-pool
   :unix-socket])

(defn run-jetty
  "Serve the Ring handler on the seat's HTTP server leaf: options :port (default 80, as ring-jetty), :host. Answers the
   leaf's {:port :stop}."
  ([handler] (run-jetty handler {}))
  ([handler options]
   (doseq [k refused]
     (when (and (contains? options k) (not (contains? #{false nil} (get options k))))
       (throw (ex-info (str "ring.adapter.jetty on cohost: option " k " needs Jetty, which this seat does not run")
                       {:cohost/unsupported (str "ring.adapter.jetty/run-jetty " k)}))))
   (ring/run-server handler (cond-> {:port (get options :port 80)}
                              (:host options) (assoc :host (:host options))))))
