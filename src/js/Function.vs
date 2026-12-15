(ns js.Function
  "js.Function — Function.prototype's call, apply and bind (CLJSJ; docs/cljs-compat/design.md §5). A function here
   is a fn; `this` is not passed (a CLJS fn does not read it — this-as is recorded as unsupported), so call and apply
   drop their first argument and bind fixes the arguments after it." {:vs/lang true}
  (:require [vs.cljs :as j]))

(j/register-class! "js.Function"
  {:super "js.Object"
   :methods {"call" (fn [f & a] (j/call* f (vec (rest a))))
             "apply" (fn [f & a] (j/call* f (vec (nth a 1 []))))
             "bind" (fn [f & a] (let [fixed (vec (rest a))] (fn [& more] (j/call* f (into fixed more)))))
             "toString" (fn [f] "function () { [native code] }")}
   :getters {"name" (fn [f] "")}})
