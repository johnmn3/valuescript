(ns vs.net.run
  "vs.net.run — eve.net's request runner: requests as data, run by the host. A face: eve.net.run's own implementation, its public surface as a vs.* namespace (INSPECT-SIMULATOR-PLAN
   U1, the vs.net row). A program names this namespace, never eve.net.run. Since eve's U2 (2026-12-09) a step may also
   ask the host's clock (now) and send requests in the background (start, answered by a later join: the platform's
   :request-start, else the requests wait for the join)."
  (:require [eve.net.run :as e]))

(def done e/done)
(def request e/request)
(def requests e/requests)
(def sleep e/sleep)
(def now e/now)
(def start e/start)
(def join e/join)
(def then e/then)
(def fmap e/fmap)
(def run e/run)
(def rng e/rng)
(def next-double e/next-double)
