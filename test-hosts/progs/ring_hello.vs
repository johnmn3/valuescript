(ns ring-hello
  "L18 C3/C8 program: a Ring handler. GET answers `hi <uri>`; POST echoes its body (the bytes of a body that is not UTF-8
   text too: :body-b64); GET /sleep/<ms> waits that long through the host's timer; GET /trap overflows the stack past the
   handler's catch (a wasm trap, not an exception); every response carries x-count, the number of requests this ONE
   instance has answered (state that lives in the program's atom)."
  (:require [vs.http.server :as server]
            [vs.host :as host]))

(def requests (atom 0))

(println "ring-hello up")

(defn- boom [k] (+ 1 (boom (inc k))))      ; no tail call: the stack runs out, which is a trap and not a throw

(server/serve
  (fn [req]
    (let [n (swap! requests inc)]
      (when (clojure.string/starts-with? (:uri req) "/trap") (boom 0))
      {:status 200
       :headers {"content-type" "text/plain" "x-count" (str n)}
       :body-b64 (when (and (= :post (:request-method req)) (:body-b64 req)) (:body-b64 req))
       :body (cond (= :post (:request-method req)) (:body req)
                   ;; GET /sleep/<ms>: the host's timer wait (the platform waits; the program is suspended meanwhile)
                   (clojure.string/starts-with? (:uri req) "/sleep/")
                   (let [ms (parse-long (subs (:uri req) 7))] (host/timer-wait ms) (str "slept " ms))
                   :else (str "hi " (:uri req)))})))
