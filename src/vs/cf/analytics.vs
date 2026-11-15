(ns vs.cf.analytics
  "vs.cf.analytics — Cloudflare Analytics Engine through the host bridge (L18 C10; vs.host's `analytics` family): one op,
   `write`, calls the Worker binding's writeDataPoint. The event and option readers are in-language.

   SHAPES. `connect` returns a map {\":backend\" \"write\" \"meter\"} of functions (string keys; :backend is
   \":cf-analytics\", or \":noop\" when the host serves no analytics family — a metering middleware calls `meter` on every
   request, so a missing binding must be harmless). Events and opts are read by `:k` key and by bare string key.

   THREAD SAFETY: no module-level mutable state; the binding name lives in the closures `connect` returns." {:vs/lang true}
  (:require [vs.host :as host]))

(defn- -pick
  "m's :k, else its bare \"k\", else `default`"
  [m k default]
  (let [v (when (map? m) (get m (keyword k)))
        v (if (nil? v) (when (map? m) (get m k)) v)]
    (if (nil? v) default v)))

(defn connect
  "Connect to the Analytics Engine binding `binding-name` (default \"ANALYTICS\") of the Worker. A host that serves no
   analytics family yields a no-op writer — `write` and `meter` both."
  ([env] (connect env "ANALYTICS"))
  ([_env binding-name]
   (if (not (host/serves? :analytics))
     {":backend" ":noop"
      "write" (fn [_event] nil)
      "meter" (fn [_req _opts] nil)}
     {":backend" ":cf-analytics"
      ;; write(event) — event: {:blobs [...strings] :doubles [...numbers] :indexes [...strings]}
      "write" (fn [event]
                (host/analytics-write binding-name (-pick event "blobs" []) (-pick event "doubles" []) (-pick event "indexes" []))
                nil)
      ;; meter(req, opts) — a usage metering event; opts: {:domain :action :status :duration-ms :bytes}
      "meter" (fn [_req opts]
                (let [domain (-pick opts "domain" "")
                      duration (let [v (-pick opts "duration-ms" nil)] (if (nil? v) (-pick opts "durationMs" 0) v))]
                  (host/analytics-write binding-name [domain (-pick opts "action" "") (str (-pick opts "status" 200))]
                                        [duration (-pick opts "bytes" 0)] [domain]))
                nil)})))

(defn meter
  "(vs.cf.analytics/meter ae req opts) — the writer's meter function."
  [ae req opts]
  ((get ae "meter") req opts))
