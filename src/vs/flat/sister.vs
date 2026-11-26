(ns vs.flat.sister
  "vs.flat.sister — eve's eve.flat.sister, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.sister under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.sister."
  (:refer-clojure :exclude [descriptor register-descriptor! register-sister! deregister! IFreezeThaw register-flat-hooks! freeze-instance thaw-instance freeze thaw field-values register-flat-rep-hook! instance->typed-rep record->typed-rep own-type-instance? own-type->typed-rep construct-flat])
  (:require [eve.flat.sister :as e]))

(def descriptor e/descriptor)
(def register-descriptor! e/register-descriptor!)
(def register-sister! e/register-sister!)
(def deregister! e/deregister!)
(def IFreezeThaw e/IFreezeThaw)
(def register-flat-hooks! e/register-flat-hooks!)
(def freeze-instance e/freeze-instance)
(def thaw-instance e/thaw-instance)
(def freeze e/freeze)
(def thaw e/thaw)
(def field-values e/field-values)
(def register-flat-rep-hook! e/register-flat-rep-hook!)
(def instance->typed-rep e/instance->typed-rep)
(def record->typed-rep e/record->typed-rep)
(def own-type-instance? e/own-type-instance?)
(def own-type->typed-rep e/own-type->typed-rep)
(def construct-flat e/construct-flat)

