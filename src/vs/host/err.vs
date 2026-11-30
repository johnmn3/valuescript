(ns vs.host.err
  "The one host-bridge throw into the guest (IMPL-PLAN section 1.4).
   A tiny namespace so Family A/B carriers can :require it at load
   without compiling all of vs.host (which times out carrier compiles).
   vs.host/raise and the carrier fail helpers both delegate here.")

(defn raise
  "Throw ex-info with the section 1.4 keys :capability, :interface,
   and :code. `extra` is an optional map of additive keys (may be nil)."
  [msg capability interface code extra]
  (throw (ex-info msg (merge {:capability capability
                              :interface interface
                              :code code}
                             (or extra {})))))
