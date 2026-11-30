(ns vs.thread.server
  "vs.thread.server — a thread server: an eve runtime attached to a domain cell over the network rung, serving a named pool (eve.thread.server). A face: eve's own implementation, its public surface as a vs.* namespace
   (INSPECT-SIMULATOR-PLAN U1 and U4). A program names this namespace, never eve.thread.server."
  (:require [eve.thread.server :as e]))

(def CORS e/CORS)
(def health e/health)
(def serve! e/serve!)
