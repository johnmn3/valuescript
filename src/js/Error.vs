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

;; the class cname, registered, and its constructor
(defn- ctor [cname]
  (when (not (= cname "js.Error")) (j/register-class! cname {:super "js.Error"}))
  (j/make-ctor cname
               (fn [& a] (make-error cname (arg a 0) (arg a 1)))
               (fn [& a] (make-error cname (arg a 0) (arg a 1)))
               []))

;; each global's name written out: THE CLJS PRELUDE gives a program that names js/ReferenceError the file that holds the
;; text (j/register-global! "ReferenceError" (src/vs/main/java.vs cljs-libs, scripts/vs-wasm-leg cljs_libs). MEASURED
;; 2026-12-29, registered through a helper: a program that names js/ReferenceError and not js/Error was not given this
;; file, and (instance? js/ReferenceError e) threw "ReferenceError is not defined" (test/cljs/dom_no_page_test.cljs)
(j/register-global! "Error" (ctor "js.Error"))
(j/register-global! "TypeError" (ctor "js.TypeError"))
(j/register-global! "RangeError" (ctor "js.RangeError"))
(j/register-global! "SyntaxError" (ctor "js.SyntaxError"))
(j/register-global! "ReferenceError" (ctor "js.ReferenceError"))
(j/register-global! "URIError" (ctor "js.URIError"))
(j/register-global! "EvalError" (ctor "js.EvalError"))
