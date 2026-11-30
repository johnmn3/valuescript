(ns vs.host.lower
  "Phase 1 F3/F4: when a host serves a family, carriers lower to the
   existing vs.host ops; with no host (the vs test venue) they stay
   in-memory. vs.host is required only on the :host backend at the
   call, not at namespace load. Preview1 fd / component resource
   identifiers may hang on a handle as :fd or :resource; the kernel
   arm path is not changed."
  (:require [clojure.string :as str]))

(defn parse-served
  "Parse a VS_HOST_OPS-shaped string into a set of family keywords."
  [v]
  (if (or (nil? v) (= v ""))
    #{}
    (set (map (fn [s] (keyword (str/trim s)))
              (str/split v #",")))))

(defn served-ops
  "An explicit set of served families (tests and handle :served).
   Live VS_HOST_OPS is read by vs.host/served, required only on the
   :host backend when the handle has no :served override."
  [override]
  override)

(defn serves?
  ([family override] (contains? (or override #{}) family)))

(defn backend
  "Handle backend: :memory (default, vs test), :host, or :stub."
  [handle]
  (or (:backend handle) :memory))

(defn preview1-fd
  "The preview1 fd integer on a Family A handle, or nil."
  [handle]
  (:fd handle))

(defn resource
  "The component resource handle on a Family A handle, or nil."
  [handle]
  (:resource handle))

(defn inherit
  "Copy lowering keys from a parent handle onto a child handle map."
  [handle more]
  (merge (select-keys handle [:backend :ops :served :fd :resource :family])
         more))

(defn lower?
  "True when this handle should use the host/stub path for `family`.
   :memory never lowers. :stub always lowers (ops come from the handle).
   :host lowers when the family is in VS_HOST_OPS or handle :served."
  [handle family]
  (let [b (backend handle)]
    (cond
      (= b :stub) true
      (= b :memory) false
      (= b :host)
      (if (contains? handle :served)
        (serves? family (:served handle))
        (do (require 'vs.host)
            ((deref (ns-resolve 'vs.host 'serves?)) family)))
      :else false)))

(defn lower-fs?
  "Fs lowers to :opfs or :fs (either satisfies a filesystem grant)."
  [handle]
  (or (lower? handle :opfs) (lower? handle :fs)))

(defn call
  "Invoke a host op. `op` is a keyword matching a vs.host var name
   (:opfs-list, :kv-get, :random-hex, :fetch, …). On :stub, the
   function is handle :ops. On :host, vs.host is required at the call."
  [handle op args]
  (if (= (backend handle) :stub)
    (let [f (get (:ops handle) op)]
      (if (nil? f)
        (throw (ex-info (str "no stub op " (pr-str op))
                        {:capability "vs.host" :interface (name op) :code "not-served"
                         :op op}))
        (apply f args)))
    (do
      (require 'vs.host)
      (apply (deref (ns-resolve 'vs.host (symbol (name op)))) args))))
