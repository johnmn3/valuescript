(ns vs.thread.net
  "vs.thread.net — the network rung: a domain cell whose rendezvous atom is a network atom at a broker (eve.thread.net). A face: eve's own implementation, its public surface as a vs.* namespace
   (INSPECT-SIMULATOR-PLAN U1 and U4). A program names this namespace, never eve.thread.net."
  (:require [eve.thread.net :as e]))

(def atom-id e/atom-id)
(def rung e/rung)
(def hello-over-disk-only e/hello-over-disk-only)
