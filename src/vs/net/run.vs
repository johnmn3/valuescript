(ns vs.net.run
  "vs.net.run — eve.net's request runner: requests as data, run by the host. A face: eve.net.run's own implementation, its public surface as a vs.* namespace (INSPECT-SIMULATOR-PLAN
   U1, the vs.net row). A program names this namespace, never eve.net.run."
  (:require [eve.net.run :as e]))

(def done e/done)
(def request e/request)
(def requests e/requests)
(def sleep e/sleep)
(def then e/then)
(def fmap e/fmap)
(def run e/run)
(def rng e/rng)
(def next-double e/next-double)
