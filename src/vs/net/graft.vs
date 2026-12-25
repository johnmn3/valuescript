(ns vs.net.graft
  "vs.net.graft — the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L8): eve.net.graft's every public name
   (eve's implementation, eve.net's bytes: eve.bin binaries since eve's U2, 2026-12-09), and the names the old VS namespace (vs.base.net.graft, base) offered that eve's do not
   take. A name both define is eve's here; a caller of the old meaning (a byte string) stays on the base until U1b moves it
   onto the binary. A program names this namespace."
  (:refer-clojure :exclude [MAGIC VERSION PREFIX BLOOM-BITS BLOOM-BYTES encode decode bloom might-contain? possible? tracking])
  (:require [eve.net.graft :as e]
            [vs.base.bin :as bytes]))

;; eve.net.graft
(def MAGIC e/MAGIC)
(def VERSION e/VERSION)
(def PREFIX e/PREFIX)
(def BLOOM-BITS e/BLOOM-BITS)
(def BLOOM-BYTES e/BLOOM-BYTES)
(def encode e/encode)
(def decode e/decode)
(def bloom e/bloom)
(def might-contain? e/might-contain?)
(def possible? e/possible?)

;; what the old net.graft offered and eve's does not (vs.base.net.graft, VS's copy of eve's codec, is deleted: U4)
(defn tracking
  "calls (thunk) with this thread's read Bloom installed: [its value, the Bloom's 512 bytes (a binary)]. Every kernel map lookup
   while it runs marks the node it ended in (eve.vs _rb_note); the Bloom is uninstalled when it returns or throws"
  [thunk]
  (vs.core/rt-read-tracking! true)
  (let [v (try (thunk) (catch Exception e (vs.core/rt-read-tracking! false) (throw e)))]
    [v (bytes/bin (vs.core/rt-read-tracking! false))]))
