(ns goog.events
  "goog.events — Closure's event listening, as reitit-frontend's history uses it (CLJSJ Phase 3,
   docs/cljs-compat/design.md §3): listen / listenOnce / unlistenByKey over the DOM's addEventListener (vs.dom), the
   handler given a goog.events.BrowserEvent that wraps the DOM event (getBrowserEvent, preventDefault, the key and
   mouse fields), and EventType's names. A listen answers its key; unlistenByKey removes exactly that listener." {:vs/lang true}
  (:require [vs.cljs :as j]))

(def EventType
  ;; make-object, not a js-object call of 46 arguments: a call to a multi-arity fn's variadic arity from another compile
  ;; window throws "Wrong number of args" (the link's defect, docs/cljs-compat/design.md §10.1; vs.dom's install avoids it
  ;; the same way). MEASURED: once THE JAVA PRELUDE of reitit's .cljc files was composed, reitit_frontend_test's windowed
  ;; compile put this namespace and vs.cljs in different windows: RUN-TRIP form 519 ArityException "(> 20)"
  (j/make-object [["CLICK" "click"] ["DBLCLICK" "dblclick"] ["MOUSEDOWN" "mousedown"] ["MOUSEUP" "mouseup"]
                  ["MOUSEMOVE" "mousemove"] ["MOUSEOVER" "mouseover"] ["MOUSEOUT" "mouseout"] ["KEYDOWN" "keydown"]
                  ["KEYUP" "keyup"] ["KEYPRESS" "keypress"] ["INPUT" "input"] ["CHANGE" "change"] ["SUBMIT" "submit"]
                  ["FOCUS" "focus"] ["BLUR" "blur"] ["LOAD" "load"] ["RESIZE" "resize"] ["SCROLL" "scroll"]
                  ["POPSTATE" "popstate"] ["HASHCHANGE" "hashchange"] ["BEFOREINPUT" "beforeinput"]
                  ["SELECTIONCHANGE" "selectionchange"] ["WHEEL" "wheel"]]))

(def -fields ["type" "target" "currentTarget" "relatedTarget" "altKey" "ctrlKey" "metaKey" "shiftKey" "button" "key"
              "keyCode" "charCode" "clientX" "clientY" "offsetX" "offsetY" "screenX" "screenY" "state"])

(defn browser-event
  "the goog.events.BrowserEvent of DOM event e: its fields copied, e itself behind getBrowserEvent"
  [e]
  (j/make-box "goog.events.BrowserEvent"
              (conj (mapv (fn [k] [k (j/get-prop e k)]) -fields) ["vsEvent" e])))

(j/register-class! "goog.events.BrowserEvent"
  {:super "js.Object"
   :methods {"getBrowserEvent" (fn [b] (j/get-prop b "vsEvent"))
             "preventDefault" (fn [b] (j/invoke (j/get-prop b "vsEvent") "preventDefault"))
             "stopPropagation" (fn [b] (j/invoke (j/get-prop b "vsEvent") "stopPropagation"))}})

(defn- types-of [type] (if (vector? type) (vec type) [type]))

(defn listen
  "listens on `src` for `type` (a name or an array of names): `f` is called with a BrowserEvent; the key"
  [src type f & r]
  (let [cap (boolean (j/js-truthy? (first r)))
        types (types-of type)
        wrapper (fn [e] (j/call-flex f [(browser-event e)]))]
    (doseq [t types] (j/invoke src "addEventListener" t wrapper cap))
    (j/make-box "goog.events.Key" [["src" src] ["types" types] ["listener" wrapper] ["capture" cap]])))

(defn unlistenByKey
  "removes the listener `k` (a listen's key) names; true when there was one"
  [k]
  (if (nil? k)
    false
    (do (doseq [t (j/get-prop k "types")]
          (j/invoke (j/get-prop k "src") "removeEventListener" t (j/get-prop k "listener") (j/get-prop k "capture")))
        true)))

(defn listenOnce
  [src type f & r]
  (let [k (atom nil)]
    (reset! k (listen src type (fn [e] (unlistenByKey (deref k)) (j/call-flex f [e])) (first r)))
    (deref k)))

(j/register-global! "goog.events.EventType" EventType)
(j/register-global! "goog.events.listen" listen)
(j/register-global! "goog.events.listenOnce" listenOnce)
(j/register-global! "goog.events.unlistenByKey" unlistenByKey)
