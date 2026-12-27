(ns clojure.lang.MultiFn
  "clojure.lang.MultiFn — a multimethod's members (defmulti makes the kernel's mfn block; vs.interop/class-name-of
   names it clojure.lang.MultiFn, an AFn): addMethod, removeMethod, preferMethod, getMethod, getMethodTable,
   getPreferTable and reset, each the clojure.core fn that does the same over the multimethod's one state atom, so a
   reflective call is a swap of that atom as defmethod's is. addMethod, removeMethod, preferMethod and reset answer
   the multimethod, as the JVM's do. MEASURED before (`vs run` usermanager, runs 32-33): clojure.java.data's
   (.addMethod ^clojure.lang.MultiFn to-java [~prim Number] conv#) threw \"No matching method addMethod found taking 2
   args for class clojure.lang.AFunction\" (RUN-TRIP form 3108)." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.lang.AFn]))

(def mf-methods
  {"addMethod"      (fn [this dv f] (defmethod-add this dv f) this)
   "removeMethod"   (fn [this dv] (remove-method this dv) this)
   "preferMethod"   (fn [this x y] (prefer-method this x y) this)
   "getMethod"      (fn [this dv] (get-method this dv))
   "getMethodTable" (fn [this] (methods this))
   "getPreferTable" (fn [this] (prefers this))
   "reset"          (fn [this] (remove-all-methods this) this)})

(i/register-class! "clojure.lang.MultiFn" {:super "clojure.lang.AFn" :interfaces ["clojure.lang.IFn"]
                                           :methods (merge clojure.lang.AFn/fn-methods mf-methods)})
