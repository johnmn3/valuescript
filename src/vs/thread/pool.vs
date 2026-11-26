(ns vs.thread.pool
  "vs.thread.pool — eve's thread pools on ValueScript (eve.thread.pool, over eve.thread-host's VS adapter: the mesh of
   vs.thread). A face: eve's own implementation, its public surface as a vs.* namespace (INSPECT-SIMULATOR-PLAN U1)."
  (:require [eve.thread.pool :as p]))

(def fixed-pool p/fixed-pool)
(def single-pool p/single-pool)
(def submit p/submit)
(def shutdown! p/shutdown!)
(def await-termination p/await-termination)
