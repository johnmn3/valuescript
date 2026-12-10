(ns veil.app.core-worker-entry
  "Veil's :core sub-thread — the Module-Worker entry, in the language.

   Compiled STANDALONE (`vs compile`, the same shape as
   src/vs/signing/*_vs_artifact.mjs) to
   src/edit/src/veil/app/core_worker_entry_vs_artifact.mjs — the TEXT the browser loads
   with `new Worker(url, {type: \"module\"})` from the page boot
   (veil.app.boot). In the artifact, the standalone preamble's imports of
   the boot artifacts point at the /vs/src/vs/ route the veil server
   serves the language tree at (rewritten from file:// at generation
   time; nothing else is touched). Every
   browser-side importer names the artifacts by that one prefix, so a realm
   holds ONE instance of each.


   Host interop throughout: every body here is a host call — the early
   message queue on `self`, the `window` alias the compiled veil.app expects,
   the hash-wasm UMD shim, V.initWorker (attach to main's shared slab), initIR,
   the worker's own runtime + browser loader, the live-page attach, the
   platform object handed to veil.app.core-worker/init!, and the message pump.
   The :core LOGIC (parse, the line-token cache, wood, render composition) is
   veil.app.core-worker (core_worker.vs), loaded through the worker's
   loader; its members are read through the worker runtime's $ns.

   The standalone preamble boots a LOCAL slab (`await V.init()`) before this
   namespace's forms run; the init message then attaches this thread to main's
   SAB pool through V.initWorker (which replaces the module-level slab), and the
   runtime the loader installs into is created AFTER that attach, so it lives
   on the shared slab. The preamble's own runtime only serves this namespace's compiled
   bodies (plain-object helpers).

   Message protocol:
     init     { slabConfig, threadId, appStateOff }   → ready
     parse    { id, path, text, newPages? }           → parse-result | error
     render   { id, stateLoc?, newPages? }            → render-result | error"
  {:vs/lang true}
  (:refer-clojure :exclude [aget aset]))

;; ── early-message queue ────────────────────────────────────────────
;; Messages that arrive before the runtime is up are queued and replayed
;; once the pump is installed. -cell holds the live handler.

(def -early-queue (js/Array.of))
(def -cell (js-obj "handle" nil "onParse" nil "onRender" nil "appStateRef" nil))
(aset -cell "handle" (fn [msg] (.push -early-queue msg)))
(.addEventListener js/self "message" (fn [ev] ((aget -cell "handle") (.-data ev))))

;; Veil's compiled app.vs references a handful of `window` globals the
;; main-thread boot installs (__VS_DISPATCH, __veilTokenCacheGet, …). They
;; are all guarded behind `if (window.X)`, so aliasing `window` to `self`
;; (which has none of them) lets the guards fall through to no-op branches.
(when (js/Object.is (js/typeof js/self.window) "undefined")
  (aset js/self "window" js/self))

(defn- -err-text [err]
  (if (nil? err) (js/String err)
    (let [stack (.-stack err)]
      (if stack stack (let [m (.-message err)] (if m m (js/String err)))))))

(defn- -post! [msg] (js/self.postMessage msg))

;; ── hash-wasm UMD shim ─────────────────────────────────────────────
;; The IR hash path requires hash-wasm; a worker has no `require`, so the
;; UMD bundle is fetched and evaluated in the global scope (indirect eval)
;; and a `require` that resolves only that module is installed. A missing
;; bundle degrades warm-cache (null digests), not correctness.

(defn- -install-hash-wasm! [text]
  (do ((js* "(0, eval)") text)
      (let [modules (js-obj "hash-wasm" js/self.hashwasm)]
        (when (js/Object.is (js/typeof js/self.module) "undefined")
          (aset js/self "module" (js-obj "exports" (js-obj))))
        (when (js/Object.is (js/typeof js/self.require) "undefined")
          (let [req (fn [name]
                      (let [m (aget modules name)]
                        (if m m (throw (js/Error. (.concat "require(\"" name "\") not available in core worker"))))))]
            (aset req "resolve" (fn [x] x))
            (aset js/self "require" req))))))

(defn- -load-hash-wasm-shim []
  (.catch
    (.then (js/Promise.resolve nil)
           (fn [_]
             (let [url (.-href (js/Reflect.construct js/URL
                                 (js/Array.of "/node_modules/hash-wasm/dist/index.umd.js"
                                              (.-origin js/self.location))))]
               (.then (.then (js/fetch url) (fn [r] (.text r)))
                      (fn [text] (-install-hash-wasm! text))))))
    (fn [_] nil)))

;; ── live-page attach ───────────────────────────────────────────────
;; Main queues per-page descriptors in msg.newPages whenever it creates
;; pages between messages; attach them into this pool before anything
;; dereferences the state Ref.

(defn- -attach-incoming-pages! [V newPages]
  (when (and (js/Array.isArray newPages) (> (.-length newPages) 0))
    (let [slab ((.-slab V))
          pool (if (nil? slab) nil (.-pool slab))]
      (when (and pool (js/Object.is (js/typeof (.-attachPage pool)) "function"))
        (loop [i 0]
          (when (< i (.-length newPages))
            (try (.attachPage pool (aget newPages i)) (catch :default _ nil))
            (recur (+ i 1))))))))

;; ── the platform object handed to veil.app.core-worker/init! ──────

(defn- -page-entry [V pageCIDHex]
  (let [slab ((.-slab V))
        pool (if (nil? slab) nil (.-pool slab))
        pages (if (nil? pool) nil (.-_pages pool))
        e1 (if (nil? pages) nil (.get pages pageCIDHex))]
    (if e1 e1
      (if (and pool (js/Object.is (js/typeof (.-get pool)) "function")) (.get pool pageCIDHex) nil))))

(defn- -resolve-state-ref [V makeBlockAddr stateLoc]
  (let [pageCIDHex (aget stateLoc "pageCIDHex")
        offset     (aget stateLoc "offset")
        entry      (-page-entry V pageCIDHex)]
    (if (nil? entry)
      (js-obj "error" (.concat "render: page " pageCIDHex " not in worker pool"))
      (js-obj "ref" (js/Reflect.construct (.-Ref V)
                      (js/Array.of (makeBlockAddr entry (long offset))))))))

(defn- -deref-app-state [V]
  (let [ref (aget -cell "appStateRef")]
    (if (nil? ref)
      (js-obj "error" "render: no stateLoc and no appStateRef")
      (js-obj "ref" ((.-deref V) ref)))))

(defn- -platform [V cst languageForExt makeBlockAddr]
  (js-obj "parse"           (.-parse cst)
          "languageForExt"  languageForExt
          "cstToEve"        (.-cstToEve cst)
          "cstType"         (.-cstType cst)
          "cstRaw"          (.-cstRaw cst)
          "cstLine"         (.-cstLine cst)
          "cstChildren"     (.-cstChildren cst)
          "cstChildIter"    (.-cstChildIter cst)
          "getSlab"         (fn [] ((.-slab V)))
          "isRef"           (.-isRef V)
          "cljToJs"         (.-clj__GT_js V)
          "now"             (fn [] (js/performance.now))
          "resolveStateRef" (fn [stateLoc] (-resolve-state-ref V makeBlockAddr stateLoc))
          "derefAppState"   (fn [] (-deref-app-state V))))

;; ── the loader ─────────────────────────────────────────────────────

(defn- -import-precompiled [path]
  (let [stripped (.replace path (js/RegExp. "^\\./") "")]
    (if (not (.endsWith stripped ".vs"))
      (js/Promise.resolve nil)
      (.catch (.then (js/import (.concat "/compiled/" stripped ".js"))
                     (fn [mod] (if (and mod (js/Object.is (js/typeof (.-install mod)) "function")) mod nil)))
              (fn [_] nil)))))

(defn- -read-file [p]
  (.then (js/fetch (.concat "/" (.replace p (js/RegExp. "^\\./") "")))
         (fn [resp] (if (.-ok resp) (.text resp) nil))))

(defn- -make-loader [createBrowserLoader]
  (createBrowserLoader (js-obj "basePaths" (js/Array.of ".")
                               "importPrecompiled" -import-precompiled
                               "readFile" -read-file)))

;; ── init ───────────────────────────────────────────────────────────

(defn- -member [$ name]
  (aget (.-$ns $) (.concat "veil.app.core-worker/" name)))

(defn- -bind-cst!
  "Bind the CST surface: the vs.cst vocab artifact + vs.lang.cst (cst.vs),
   installed into THIS runtime once (distinctive-member probes), given the
   slab platform, and read back as a call-time Proxy view keyed by the
   camelCase member names (cstType, cstRaw, …)."
  [$ V pair]
  (let [ns (aget $ "$ns")]
    (when (nil? (aget ns "vs.cst/cst-type")) (.install (aget pair 0) $ ns))
    (when (nil? (aget ns "vs.lang.cst/cstType")) (.install (aget pair 1) $ ns))
    ((aget ns "vs.lang.cst/setPlatform") (js-obj "slab" (fn [] ((.-slab V))) "isRef" (.-isRef V)))
    (js/Proxy. (js/Reflect.construct js/Object (js/Array.of))
               (js-obj "get" (fn [_t k] (aget ns (.concat "vs.lang.cst/" (js/String k))))))))

(defn- -wire-core! [$ mods msg]
  (let [V     (aget mods "V")
        cst   (-bind-cst! $ V (aget mods "cst"))
        init  (-member $ "init!")
        onParse   (-member $ "on-parse")
        onRender  (-member $ "on-render")
        getTokens (-member $ "get-cst-line-tokens")]
    (when (not (and (js/Object.is (js/typeof init) "function")
                    (js/Object.is (js/typeof onParse) "function")
                    (js/Object.is (js/typeof onRender) "function")
                    (js/Object.is (js/typeof getTokens) "function")))
      (throw (js/Error. "veil.app.core-worker missing init!/on-parse/on-render/get-cst-line-tokens")))
    (aset -cell "onParse" onParse)
    (aset -cell "onRender" onRender)
    (init (-platform V cst (aget mods "languageForExt") (aget mods "makeBlockAddr")))
    ;; Register the CST-token lookup so editor-line sees the cache.
    (aset (.-$ns $) "veil.app/get-cst-line-tokens"
          (fn [filePath lineNum]
            (let [r (getTokens filePath lineNum)] (if (nil? r) nil r))))
    ;; Reconstruct main's appState atom via its slab offset.
    (when (js/Object.is (js/typeof (aget msg "appStateOff")) "number")
      (aset -cell "appStateRef" (js/Reflect.construct (.-Ref V) (js/Array.of (aget msg "appStateOff")))))
    (-post! (js-obj "type" "ready"))))

(defn- -init! [mods msg]
  (let [V (aget mods "V")
        cfg (js/Object.assign (js-obj) (aget msg "slabConfig")
                              (js-obj "threadId" (long (or (aget msg "threadId") 0))))]
    (.then ((.-initWorker V) cfg)
           (fn [_]
             ((aget mods "initIR"))
             (let [$ ((aget mods "createRuntime"))]
               (aset $ "$opts" (js/Object.assign (js-obj) (.-$opts $) (js-obj "lazyRegisterSource" true)))
               ;; Pulls veil.app transitively via the ns :require.
               (.then (.require (-make-loader (aget mods "createBrowserLoader")) "veil.app.core-worker" $)
                      (fn [_] (-wire-core! $ mods msg))))))))

;; ── the pump ───────────────────────────────────────────────────────

(defn- -not-ready! [msg]
  (-post! (js-obj "type" "error" "id" (aget msg "id") "error" "core not ready")))

(defn- -dispatch [mods msg]
  (let [type (aget msg "type") V (aget mods "V")]
    (if (js/Object.is type "init")
      (-init! mods msg)
      (if (js/Object.is type "parse")
        (let [onParse (aget -cell "onParse")]
          (if (nil? onParse) (-not-ready! msg)
            (do (-attach-incoming-pages! V (aget msg "newPages"))
                (-post! (onParse msg)))))
        (if (js/Object.is type "render")
          (let [onRender (aget -cell "onRender")]
            (if (nil? onRender) (-not-ready! msg)
              (do (-attach-incoming-pages! V (aget msg "newPages"))
                  (.then (js/Promise.resolve (onRender msg)) (fn [reply] (-post! reply))))))
          nil)))))

(defn- -handle [mods msg]
  (.catch (.then (js/Promise.resolve nil) (fn [_] (-dispatch mods msg)))
          (fn [err]
            (-post! (js-obj "type" "error"
                            "id" (if (nil? msg) nil (aget msg "id"))
                            "error" (-err-text err))))))

(defn- -install-pump! [mods]
  (aset -cell "handle" (fn [msg] (-handle mods msg)))
  (let [queued (.splice -early-queue 0)]
    (loop [i 0]
      (when (< i (.-length queued))
        ((aget -cell "handle") (aget queued i))
        (recur (+ i 1))))))

;; ── bootstrap ──────────────────────────────────────────────────────
;; The six modules the worker needs, imported from the /valuescript/ route
;; (lang/registry is optional: older runtimes have generic parse only).

(defn- -import-registry []
  (.catch (.then (js/import "/valuescript/lang/registry.js") (fn [m] (.-languageForExt m)))
          (fn [_] nil)))

(defn- -load-modules []
  (.then (js/Promise.all (js/Array.of (js/import "/vs/src/vs/core_surface_boot_artifact.mjs")
                                      (js/Promise.all (js/Array.of (js/import "/valuescript/cst_boot_artifact.mjs") (js/import "/valuescript/lang/cst.vs.js")))
                                      (-import-registry)
                                      (js/import "/vs/src/vs/runtime_host_boot_artifact.mjs")
                                      (js/import "/vs/src/vs/browser_loader_boot_artifact.mjs")
                                      (js/import "/vs/src/vs/core_host_boot_artifact.mjs")))
         (fn [ms]
           (js-obj "V"                   (.-V (aget ms 0))
                   "initIR"              (.-initIR (aget ms 0))
                   "cst"                 (aget ms 1)
                   "languageForExt"      (aget ms 2)
                   "createRuntime"       (.-createRuntime (aget ms 3))
                   "createBrowserLoader" (.-createBrowserLoader (aget ms 4))
                   "makeBlockAddr"       (.-makeBlockAddr (aget ms 5))))))

(defn- -bootstrap []
  (.catch (.then (.then (-load-hash-wasm-shim) (fn [_] (-load-modules)))
                 (fn [mods] (-install-pump! mods)))
          (fn [e]
            (js/console.error "[core-worker] bootstrap failed:" e)
            (-post! (js-obj "type" "error" "error" (-err-text e))))))

(-bootstrap)
