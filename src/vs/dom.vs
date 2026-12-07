(ns vs.dom
  "vs.dom — the DOM at the language level: a ClojureScript program's document, window and page globals (js/document,
   js/d3, js/confetti …) are the page's own objects, reached through eve.dom (VS over eve: vendor/eve's
   src/eve/dom/core.cljc, the guest side every eve host shares; adapters/dom/vs, its ValueScript host). A property read,
   write or method call of a page object is an eve.dom op; writes and calls the core knows answer nothing are queued and
   cross in one frame with the next op that needs an answer, or when the queue is flushed. A frame is one request of the
   vs.host bridge's :evedom family; the page runs it with eve.dom.screen, the executor every eve guest uses
   (src/term/hosts/browser: dom.js and eve's page bundle).

   A program function crosses where the page calls it later — an on* property, a listener, a timer, an animation frame,
   a promise reaction — and the page's call of it arrives as an :evedom event, run by run!'s loop.

   With no page (the host serves no :evedom) nothing is installed: a program that reads js/document there throws the
   ReferenceError JavaScript would — unless it asks for eve.dom's headless document (headless!): a model DOM in-process,
   the same ops answered by eve.dom.headless instead of a page (tests, server-side renders)." {:vs/lang true}
  (:require [vs.cljs :as j]
            [vs.host :as host]
            [eve.dom.core :as core]
            [eve.dom.vs-host :as dh]))

(defn browser?
  "does this program have a page (its host serves the :evedom family)?"
  []
  (host/serves? :evedom))

(def -installed (atom false))

(defn install!
  "with a page: eve.dom attached, document and window the page's, its animation frames the page's, and every global no
   shim registers the page's own (vs.cljs/set-global-miss!); called by this namespace's load. Without a page: nothing"
  []
  (when (and (browser?) (not (deref -installed)))
    (reset! -installed true)
    (dh/attach!)
    (j/register-global! "document" (core/document))
    (j/register-global! "window" (core/window))
    (j/register-global! "requestAnimationFrame" (fn [f] (core/request-animation-frame f)))
    (j/register-global! "cancelAnimationFrame" (fn [id] (core/cancel-animation-frame id)))
    (j/set-global-miss! (fn [k] (core/page-global k))))
  nil)

(defn headless!
  "eve.dom over eve.dom.headless's model document, in-process (no page): a fresh document — <html><head><body><div
   id=\"app\"> — whose document, window and animation frames are the program's js/document, js/window and
   requestAnimationFrame. A program with a page keeps its page."
  []
  (when-not (browser?)
    (reset! -installed :headless)
    (dh/attach-headless!)
    (j/register-global! "document" (core/document))
    (j/register-global! "window" (core/window))
    (j/register-global! "requestAnimationFrame" (fn [f] (core/request-animation-frame f)))
    (j/register-global! "cancelAnimationFrame" (fn [id] (core/cancel-animation-frame id)))
    (j/set-global-miss! (fn [k] (core/page-global k))))
  nil)

(defn flush!
  "sends what is queued for the page now; on the headless document, then runs the program's callbacks it filed
   (listeners an event reached)"
  []
  (when (deref -installed) (core/flush!))
  (when (= :headless (deref -installed)) (dh/headless-pump!))
  nil)

(defn frame!
  "on the headless document: runs the animation frames requested so far (a page would at its next frame), then the
   callbacks they filed; with a page, nothing (the page runs its own)"
  []
  (when (= :headless (deref -installed)) (dh/headless-frame!))
  nil)

(defn page-set!
  "sets property `k` of page object `o` to `v` ON THE PAGE, whatever the key: a plain (set! (.-k o) v) keeps a key the
   program's own (\"__…\", a namespaced key) on the program's side, as eve.dom does; a page that waits for a flag it
   reads itself (inspect's window.__INSPECT_READY__) needs it written there. Answers v"
  [o k v]
  (core/op-set! (core/meta-of o) k v))

(defn page-get
  "property `k` of page object `o` read ON THE PAGE, whatever the key — page-set!'s reader: a plain (.-k o) of a key the
   program's own (\"__…\", a namespaced key) answers the program's side, nil when the program never set it, so a page
   global the page itself wrote there (a config the server injects as window.__…__) is read here"
  [o k]
  (core/op-get (core/meta-of o) k))

(defn request-animation-frame!
  "calls `f` with the timestamp of the page's next animation frame"
  [f]
  (core/request-animation-frame f))

(defn- pending? [] (host/open?))

(defn- wait!
  "the loop's wait: the queue flushed, then the page's events (callbacks the page called) run as they arrive, up to `ms`"
  [ms]
  (core/flush!)
  (dh/pump! ms)
  (core/flush!)
  nil)

(defn run!
  "the program's last form: the event loop — microtasks, timers, and (with a page) the page's calls of the program's
   functions — until nothing is pending; with a page, until the page closes"
  []
  (flush!)
  (when (true? (deref -installed)) (j/set-host! {:pending? pending? :wait wait!}))
  (j/run-loop!)
  (flush!)
  nil)

(install!)
