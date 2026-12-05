(ns veil.app.boot-entry
  "The Veil editor's browser boot text (served as /boot.js), in the
   language.

   Compiled STANDALONE (`vs compile`, the same shape as
   src/vs/signing/*_vs_artifact.mjs — a page has no `$ns` reader before

   its runtime exists) to src/veil/app/boot_entry_vs_artifact.mjs, the TEXT the
   HTML shell loads as <script type=\"module\" src=\"/boot.js\"> (server.vs
   serves the artifact there). The one step after the compile is the
   preamble's absolute file:// boot-artifact imports rewritten to the
   /vs/src/vs/ route the veil server serves the language tree at, so
   every importer in the page names the same URLs and a realm holds ONE
   instance of each artifact.


   The standalone preamble boots the runtime (`await V.init()`) before this
   namespace's forms run: the HTML shell sets window.__VS_WASM_RUNTIME first
   so the kernel floor arms, and the preamble's slab IS the page's slab. What
   follows is host interop written in .vs: initIR, the page's runtime
   (lazy CST registration), the browser loader (importPrecompiled / readFile /
   onNs), loader.require('veil.app'), the two tracked compiled modules installed into the
   runtime (veil.app.text-buffer, then veil.app.boot), veil.app.boot/run! —
   which owns everything after — and the boot-error surface.")

(js/console.log "[boot.js] module loading...")

(defn- -progress! [msg pct]
  (try (when js/window.__veilBootProgress (js/window.__veilBootProgress msg pct))
       (catch :default _ nil))
  nil)

(defn- -strip-dot [path] (.replace path (js/RegExp. "^\\./") ""))

(defn- -import-precompiled
  "./veil/app/tabs.vs → the server's /compiled/veil/app/tabs.vs.js, an ES
   module exporting install($, $ns) the server precompiled once; nil on a
   404 / compile error so the loader falls back to the raw /veil/<path>.vs."
  [path]
  (let [stripped (-strip-dot path)]
    (if (not (.endsWith stripped ".vs"))
      (js/Promise.resolve nil)
      (.catch (.then (js/import (.concat "/compiled/" stripped ".js"))
                     (fn [mod] (if (and mod (js/Object.is (js/typeof (.-install mod)) "function")) mod nil)))
              (fn [_] nil)))))

(defn- -read-file [path]
  (.then (js/fetch (.concat "/" (-strip-dot path)))
         (fn [resp] (if (.-ok resp) (.text resp) nil))))

(defn- -on-ns
  "Boot progress: veil.app + ~7 deps expected."
  [counter ns kind]
  (vs.core/aset counter "n" (+ (vs.core/aget counter "n") 1))
  (let [pct (+ 20 (long (js/Math.min 70 (js/Math.round (* (/ (double (vs.core/aget counter "n")) 8) 70)))))]
    (-progress! (.concat (if (js/Object.is kind "precompiled") "loading " "compiling ") ns "…") pct)))

(defn- -make-loader [createBrowserLoader]
  (let [counter (js-obj "n" 0)]
    (createBrowserLoader (js-obj "basePaths" (js/Array.of ".")
                                 "onNs" (fn [ns kind] (-on-ns counter ns kind))
                                 "importPrecompiled" -import-precompiled
                                 "readFile" -read-file))))

(defn- -err-text [err]
  (let [s (.-stack err)]
    (if s s (let [m (.-message err)] (if m m (js/String err))))))

(defn- -boot-error! [err]
  (try (when js/window.__veilBootError (js/window.__veilBootError err))
       (catch :default _ nil))
  (vs.core/aset (js/document.getElementById "app") "innerHTML"
        (.concat "<pre style=\"color:#f38ba8;padding:20px;font-family:monospace\">Veil boot error:\n"
                 (-err-text err) "</pre>"))
  (js/console.error "[Veil] Boot error:" err)
  nil)

(defn- -load-modules
  "The language tree's artifacts (one instance per realm at /vs/src/vs/), the
   CST pair (vs.cst + vs.lang.cst), and the page's two tracked compiled modules."
  []
  (.then (js/Promise.all (js/Array.of (js/import "/vs/src/vs/core_surface_boot_artifact.mjs")
                                      (js/import "/vs/src/vs/runtime_host_boot_artifact.mjs")
                                      (js/import "/vs/src/vs/browser_loader_boot_artifact.mjs")
                                      (js/Promise.all (js/Array.of (js/import "/valuescript/cst_boot_artifact.mjs") (js/import "/valuescript/lang/cst.vs.js")))
                                      (js/import "/veil/app/text_buffer.vs.js")
                                      (js/import "/veil/app/boot.vs.js")))
         (fn [ms]
           (js-obj "V"                   (.-V (vs.core/aget ms 0))
                   "initIR"              (.-initIR (vs.core/aget ms 0))
                   "createRuntime"       (.-createRuntime (vs.core/aget ms 1))
                   "createBrowserLoader" (.-createBrowserLoader (vs.core/aget ms 2))
                   "cst"                 (vs.core/aget ms 3)
                   "tb"                  (vs.core/aget ms 4)
                   "boot"                (vs.core/aget ms 5)))))

(defn- -bind-cst!
  "Bind the CST surface: the vs.cst vocab artifact + vs.lang.cst (cst.vs),
   installed into THIS runtime once (distinctive-member probes), given the
   slab platform, and read back as a call-time Proxy view keyed by the
   camelCase member names (cstType, cstRaw, …)."
  [$ V pair]
  (let [ns (vs.core/aget $ "$ns")]
    (when (nil? (vs.core/aget ns "vs.cst/cst-type")) (.install (vs.core/aget pair 0) $ ns))
    (when (nil? (vs.core/aget ns "vs.lang.cst/cstType")) (.install (vs.core/aget pair 1) $ ns))
    ((vs.core/aget ns "vs.lang.cst/setPlatform") (js-obj "slab" (fn [] ((.-slab V))) "isRef" (.-isRef V)))
    (js/Proxy. (js/Reflect.construct js/Object (js/Array.of))
               (js-obj "get" (fn [_t k] (vs.core/aget ns (.concat "vs.lang.cst/" (js/String k))))))))

(defn- -run-boot!
  "Install the two compiled modules into the page's runtime (text-buffer first: boot.vs
   reads it through $ns) and hand the boot to veil.app.boot/run!."
  [mods $ loader]
  (let [ns (vs.core/aget $ "$ns") cst (-bind-cst! $ (vs.core/aget mods "V") (vs.core/aget mods "cst"))]
    (when (nil? (vs.core/aget ns "veil.app.text-buffer/lineOffsets")) (.install (vs.core/aget mods "tb") $ ns))
    (when (nil? (vs.core/aget ns "veil.app.boot/run!")) (.install (vs.core/aget mods "boot") $ ns))
    (-progress! "finishing…" 92)
    ((vs.core/aget ns "veil.app.boot/run!")
     (js-obj "V" (vs.core/aget mods "V") "$" $ "loader" loader
             "init" (let [i js/window.__VEIL_INIT] (if i i (js-obj)))
             "cst" (js-obj "cstType" (.-cstType cst) "cstRaw" (.-cstRaw cst) "cstLine" (.-cstLine cst)
                           "cstChildren" (.-cstChildren cst) "cstChildIter" (.-cstChildIter cst))))
    nil))

(defn- -boot-with [mods]
  ;; the preamble's V.init() booted the page's slab; initIR + the runtime here
  (-progress! "initializing runtime…" 5)
  ((vs.core/aget mods "initIR"))
  (let [$ ((vs.core/aget mods "createRuntime"))]
    ;; lazy CST registration: boot-time _registerSource parsed every namespace's
    ;; CST up front (~30–60 s); the CST is built on first structural-editing access
    (vs.core/aset $ "$opts" (js/Object.assign (js-obj) (vs.core/aget $ "$opts") (js-obj "lazyRegisterSource" true)))
    (-progress! "runtime ready" 15)
    (let [loader (-make-loader (vs.core/aget mods "createBrowserLoader"))]
      (-progress! "loading editor sources…" 18)
      (.then (.require loader "veil.app" $)
             (fn [_] (-run-boot! mods $ loader))))))

(defn- -boot []
  (.catch (.then (-load-modules) (fn [mods] (-boot-with mods)))
          (fn [err] (-boot-error! err))))

;; boot when the DOM is ready
(if (js/Object.is js/document.readyState "loading")
  (js/document.addEventListener "DOMContentLoaded" (fn [] (-boot)))
  (-boot))
