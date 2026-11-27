(ns vs.net.broker
  "vs.net.broker — eve's passive atom broker on ValueScript (eve.net.broker: WIRE.md §2–§3's routes — create, deref,
   cas-root, release-reader, renew-lease, presign — over rows behind IAtomRows). A face: eve's own implementation, its
   public surface as a vs.* namespace (INSPECT-SIMULATOR-PLAN U1, the vs.net row). A program names this namespace, never
   eve.net.broker: the front finds an eve.* namespace for VS's own trees and eve's only (vs.main.compose
   eve-internal-requirer?), so atom.broker's Coordinator (broker.coordinator.core, broker.coordinator.rows) reaches the
   broker through here."
  (:require [eve.net.broker :as b]))

(def IAtomRows b/IAtomRows)
(def -row b/-row)
(def -create! b/-create!)
(def -cas! b/-cas!)
(def -lease! b/-lease!)
(def -release! b/-release!)
(def -renew! b/-renew!)
(def -lease-floor b/-lease-floor)

(def row-step b/row-step)
(def lease-ops b/lease-ops)
(def mem-rows b/mem-rows)
(def CORS b/CORS)
(def route b/route)
(def dispatch b/dispatch)
(def broker b/broker)
