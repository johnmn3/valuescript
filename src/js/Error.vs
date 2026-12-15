(ns js.Error
  "js.Error — JavaScript's Error and its standard subclasses (CLJSJ; docs/cljs-compat/design.md §5). An error is a
   box that also carries :message, so ex-message reads it, and (catch :default e) catches it. ex-info values are
   Errors too (vs.cljs/instance-of?), as cljs.core.ExceptionInfo is." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn- arg [args k] (nth args k nil))

(defn make-error [cname msg opts]
  (let [e (j/js-error cname (if (nil? msg) "" (j/to-str msg)))]
    (when (and (j/box? opts) (j/has-prop? "cause" opts)) (j/set-prop! e "cause" (j/get-prop opts "cause")))
    e))

(j/register-class! "js.Error"
  {:super "js.Object"
   :methods {"toString" (fn [e] (let [nm (j/get-prop e "name") m (j/get-prop e "message")]
                                  (if (or (nil? m) (= m "")) (j/to-str nm) (str nm ": " m))))}
   :getters {"stack" (fn [e] (str (j/get-prop e "name") ": " (j/get-prop e "message")))}})

(defn- define! [cname]
  (when (not (= cname "js.Error")) (j/register-class! cname {:super "js.Error"}))
  (j/register-global! (subs cname 3)
    (j/make-ctor cname
                 (fn [& a] (make-error cname (arg a 0) (arg a 1)))
                 (fn [& a] (make-error cname (arg a 0) (arg a 1)))
                 [])))

(define! "js.Error")
(define! "js.TypeError")
(define! "js.RangeError")
(define! "js.SyntaxError")
(define! "js.ReferenceError")
(define! "js.URIError")
(define! "js.EvalError")
