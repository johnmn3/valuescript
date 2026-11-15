;; core_module.vs — collator for the standalone core.wasm (kernel core.vs: type-byte dispatch + the value codec).
;;
;; core.vs defines its own `module-form`; scripts/kernel-module-build reads `vs.kernel.wasm.<name>_module/module-form`,
;; so this file names core.vs's form under the builder's convention, as runtime_module.vs does for runtime.vs:
;;
;;   scripts/kernel-module-build core          # writes src/vs/kernel/wasm/core.wasm
;;   scripts/kernel-module-build --check core  # builds into the work dir and cmp's against the committed module
;;
;; vs/test/core-census/kernel_v3_vec.py's REF row instantiates the module over kernel.wasm's exports (CORE_WASM).

(ns vs.kernel.wasm.core_module {:vs/lang true}
  (:require [vs.kernel.wasm.core :as core]))

(def module-form core/module-form)
