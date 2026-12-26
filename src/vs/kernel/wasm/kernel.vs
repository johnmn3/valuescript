;; kernel.vs — top-level collator for the single-module kernel.
;;
;; Each child module (alloc.vs, atom.vs, eve.vs, hamt.vs, rb.vs, vec.vs,
;; list.vs, string.vs, serial.vs, sha256.vs, xxhash.vs, …) exposes a `body` var holding a vector of DSL
;; forms — no (wasm/module …) wrapper. This file splices them all into
;; one (wasm/module …) form that the DSL compiles to kernel.wasm.
;;
;; Imports + top-level globals live here. Per-module globals + defns
;; + exports get spliced in by order of require.
;;
;; Slice 1 collated alloc + helpers. Slice 2 landed atom.vs alongside
;; a helpers-level `swap_and_retry` that references `atom_cas`, so
;; kernel.vs must splice atom before helpers (the splicer treats the
;; module as an order-independent symbol table, but keeping the order
;; {alloc, atom, helpers} matches the logical layering: alloc →
;; atom → helpers). Later slices append to the require-graph below.

(ns vs.kernel.wasm.kernel {:vs/lang true}
  (:require [vs.kernel.wasm.alloc   :as a]
            [vs.kernel.wasm.atom    :as at]
            [vs.kernel.wasm.sha256  :as sha]
            [vs.kernel.wasm.xxhash  :as xx]
            [vs.kernel.wasm.eve     :as eve]
            [vs.kernel.wasm.hamt    :as hm]
            [vs.kernel.wasm.rb      :as rb]
            [vs.kernel.wasm.vec     :as vc]
            [vs.kernel.wasm.vec-transient :as vt]
            [vs.kernel.wasm.list    :as ll]
            [vs.kernel.wasm.string  :as st]
            [vs.kernel.wasm.serial  :as ser]
            [vs.kernel.wasm.field_bn254 :as fld]
            [vs.kernel.wasm.poseidon2 :as p2]
            [vs.kernel.wasm.merkle  :as mk]
            [vs.kernel.wasm.retire  :as rt]
            [vs.kernel.wasm.bnd     :as bnd]
            [vs.kernel.wasm.aes     :as aes]
            [vs.kernel.wasm.gcm     :as gcm]
            [vs.kernel.wasm.ks      :as ks]
            [vs.kernel.wasm.enc     :as enc]
            [vs.kernel.wasm.sstruct :as sst]
            [vs.kernel.wasm.sarr    :as sar]
            [vs.kernel.wasm.kval    :as kv]
            [vs.kernel.wasm.kcoll   :as kc]
            [vs.kernel.wasm.kmap    :as km]
            [vs.kernel.wasm.eve-core :as ec]
            [vs.kernel.wasm.eve-hamt-util :as ehu]
            [vs.kernel.wasm.tally   :as tl]
            [vs.kernel.wasm.extcid  :as xc]
            [vs.kernel.wasm.attest  :as ats]
            [vs.kernel.wasm.numtower :as nt]
            [vs.kernel.wasm.hmemo   :as hmo]
            [vs.kernel.wasm.thread-word :as thw]
            [vs.kernel.wasm.sha512  :as sha512]
            [vs.kernel.wasm.ed25519 :as ed]))

;; Build a (wasm/module …) list by stitching the imports vector together
;; with each child module's body vector, then wrapping in
;; `(apply list …)` so parse-module's `(list? …)` check matches.
;;
;; Order matters only for human readability — the parse-module pass
;; buckets forms by head symbol before compiling, so a helpers
;; function that calls alloc_block resolves fine regardless of
;; splice order.
;;
;; Uses `(reduce into [] …)` instead of `(vec (concat …))` because
;; the VS runtime's `concat` fast-path for two vector arguments
;; (core.js → eve/vec_rrb.js/rrbConcat) mis-orders the second
;; vector's elements past a certain index, nil'ing out a middle
;; range. `into` reduces conj over each source, which goes through
;; the transient-vector path and doesn't hit the buggy concat
;; route. Repro at the REPL:
;;   (vec (concat '[1 2 3 4 5 6 7 8 9 10]
;;                '[100 200 300 400 500 600 700 800 900 1000]))
;;   => [1..10 100 200 300 nil nil nil nil nil nil 1000]   ✗
;;   (reduce into [] [<same two>])
;;   => [1..10 100..1000]                                  ✓
;; raw-crypto-body: the body's forms with every defn marked :raw-memory (its attribute map given one, or the key added)
;; — what aes.vs and gcm.vs spell in their own source, applied here so sha512.vs and ed25519.vs stay the same text the
;; standalone ed25519_module.vs splices (a standalone module is plaintext: the flag changes nothing there)
(defn- raw-defn [f]
  (if (and (seq? f) (or (= (first f) 'wasm/defn) (= (first f) 'wasm/defn-)))
    (let [h (first f) nm (second f) a (nth f 2) more (drop 3 f)]
      (if (map? a)
        (apply list h nm (assoc a :raw-memory true) more)
        (apply list h nm {:raw-memory true} a more)))
    f))
(defn- raw-crypto-body [body] (reduce (fn [acc f] (conj acc (raw-defn f))) [] body))

(def module-body
  (reduce into []
    [ '[(wasm/import env/memory :memory 1 32768 :shared :as data)]
      ;; NOTE (PT-12): kernel.wasm deliberately imports ONLY env/memory.
      ;; The page-CID salt is HOST-PROVISIONED (VSv1 architecture: the JS
      ;; host supplied entropy via node:crypto/getRandomValues; the kernel
      ;; only consumed it). A wasi_snapshot_preview1 import here would
      ;; break wasmtime --preload consumers (vs/test/kernel-set-image):
      ;; wasmtime cannot satisfy WASI imports of preloaded modules. Hosts
      ;; write 32 bytes of entropy to PAGE_CID_SALT_OFF (592) before first
      ;; allocation; the shipped valuescript.wasm already imports
      ;; wasi clock_time_get via program_runtime and can seed it at boot.
      ;; Order reflects logical dependency (alloc is foundational;
      ;; atom and the hash fns are standalone but come before eve;
      ;; eve calls atom_alloc + is a peer of the hashes — parse-module
      ;; is order-independent at link time but this grouping reads more
      ;; naturally. helpers.vs, which once spliced last, is deleted.)
      a/body
      at/body
      sha/body
      xx/body
      eve/body
      hm/body
      rb/body
      vc/body
      ;; vec_transient: the 6 pure in-place ops + the 3 alloc/seal lifecycle
      ;; ops (vec_transient / vec_push_mut_spill / vec_persistent) that were
      ;; once spliced into the binary by hand. kernel-body
      ;; carries NO env/memory import (provided above) and resolves alloc.vs /
      ;; eve.vs primitives at collate time, so the kernel rebuilds from source.
      vt/kernel-body
      ll/body
      st/body
      ser/body
      ;; (lazy.vs, the kernel's chunked-seq carrier, is retired: c-speed U2.1 K6f, decision (f) — no module imported its
      ;; chunk blocks, and the program's lazy seqs are core.vs's frames)
      fld/body
      ;; poseidon2.vs + merkle.vs — the aegis commitment machinery over the field (KW1-KW3,
      ;; docs/vs-crypto-libs/kernel-wasm-crypto-plan.md): split out of field_bn254.vs, same flat namespace.
      p2/body
      mk/body
      rt/body
      ;; bnd.vs — the per-thread binding stack (L05 C7): per-instance globals + slab blocks of [name value] pairs;
      ;; vars.vs and program-runtime read a thread's bindings before the var table's roots. Depends on alloc.vs
      ;; (alloc_block / free_block_off), retire.vs (the hold ledger), string.vs; every symbol `bnd_`/`BND_` prefixed.
      bnd/body
      ;; aes.vs — AES-256-CTR keystream (slab encryption stays: K1/K2 ruling
      ;; 2026-09-03). Every symbol is `aes_`/`AES_` prefixed; depends only on
      ;; alloc.vs (`claim_region` for the S-box region, header slot 476).
      aes/body
      ;; gcm.vs — AES-256-GCM (NIST SP 800-38D), GHASH + the mode over aes.vs's block function and CTR keystream
      ;; (L16 C7, TL-03: the AEAD `vs.crypto/aead-seal` / `aead-open` rows of program_runtime.vs call it). Stateless: the
      ;; context is the caller's block, no header cell, no allocation; every symbol `gcm_`/`aes_gcm_` prefixed.
      gcm/body
      ;; ks.vs — the K1 in-kernel keystream shims (ks_load*/ks_store*/
      ;; ks_copy/ks_fill + ks_enable/ks_disable). In the plaintext build they
      ;; are unreferenced exports; the K1 variant (RUNTIME_KEYSTREAM=1) emits
      ;; every data-memory load/store as a call into them. Depends on alloc.vs
      ;; + aes.vs; header slots 480/484/488.
      ks/body
      ;; enc.vs — the slab-encryption key ring (K-7, 2026-09-03 pivot): GAK
      ;; record + EEK ring over the root region (crypto.js layout), HMAC/HKDF-
      ;; SHA256, derive_block_key, blob_iv. Depends on alloc.vs + sha256.vs.
      enc/body
      ;; sstruct.vs + sarr.vs — the slab-struct / slab-array genus (K-6, the
      ;; 2026-09-03 pivot): slab-resident shape registry (hamt at header slot
      ;; 492) + fixed-layout struct blocks; contiguous mixed-value array.
      ;; Depend on alloc/eve/hamt/string/xxhash.
      sst/body
      sar/body
      ;; kval/kcoll/kmap — the k_*.wat twins ported (K1 step 3): knc's key/value
      ;; codecs run INSIDE the kernel, so the K1 build lowers them. (set.vs,
      ;; ksort.vs and helpers.vs, which nothing reached, were deleted by EM0
      ;; unit 2: docs/eve-migration/DEAD-CODE.md §2. kval.vs is kept: the KW3
      ;; gate, test/aegis/kw3_merkle_parity_test.js, builds its sidecar values
      ;; with tvs / tvk / tvr / tvg.)
      kv/body
      kc/body
      km/body
      ;; eve_core.vs — eve's core in the kernel (core down): the Clojure semantics eve's code calls, over the kernel's
      ;; own basics; every symbol `ec_`/`EC_` prefixed. eve_hamt_util.vs — eve.hamt-util's HAMT bit helpers compiled INTO
      ;; the kernel by toolchain/eve-kernel (GENERATED: `valuescript.wasm compile pair`'s modules for eve/src, renamed,
      ;; their calls named to eve-core; its Murmur3 left out), every symbol `eve_hamt_util__` prefixed, and the closure
      ;; dispatch of its run (ec_dispatch0…3).
      ec/body
      ehu/body
      ;; MD-2: the canonical-form verifier (hamt.vs THE CANONICAL-FORM VERIFIER, vec.vs's twin), which eve.vs's adopt
      ;; row calls before a block is installed
      hm/canon-body
      vc/canon-body
      ;; tally.vs — THE TALLY (the atom-domain implementation, Phase 1; atom-domains.md §4.1 RULED 2026-10-20): writer-
      ;; maintained holder counts with deferred release, the per-attempt allocation log, the page labels' domain helpers.
      ;; LAST in the splice, so every function before it keeps its index. alloc.vs calls tl_log_note / tl_forget /
      ;; alloc_domain_of_id; it calls retire.vs's epoch, reader-ring and layout helpers.
      tl/body
      ;; extcid.vs — THE ExtCID v3 layout's constants, defined once (aegis/docs/extcid-v3/FORMAT.md; IMPL-PLAN §2.4 A).
      ;; Globals only, no function: spliced after tally.vs so every existing function and global keeps its index.
      xc/body
      ;; attest.vs — THE ATTESTATION (IMPL-PLAN §5 A2): a record's attested band and seal, an atom root's stamp, the
      ;; header readers. LAST, after extcid.vs, so every existing function and global keeps its index.
      ats/body
      ;; numtower.vs — THE EXACT NUMBERS (BIGINT / RATIO / BIGDEC), moved from program_runtime.vs so there is one
      ;; definition: program_runtime.vs imports every one it calls, eve_core.vs's number rows call them. LAST, after
      ;; attest.vs, so every existing function and global keeps its index.
      nt/body
      ;; hmemo.vs — THE PER-THREAD HASH MEMO (model-migration Phase 3 P2, census V20): a collection's `hash` word
      ;; memoized per thread, keyed by the root's digest (EH1), replacing the hash-word cache written into published
      ;; roots. LAST, after numtower.vs, so every existing function and global keeps its index.
      hmo/body
      ;; thread_word.vs — THE PER-THREAD RUNTIME WORDS (model-migration P6, census V12): rand's state, the STM transaction
      ;; in force and a foreign thread's binding base, ThreadUnsafe_ globals of the instance where program_runtime.vs's box
      ;; table kept one word for every thread. LAST, after hmemo.vs, so every existing function and global keeps its index.
      thw/body
      ;; sha512.vs + ed25519.vs — THE KERNEL'S ED25519 (#21, 2026-12-08): SHA-512 and Ed25519 (RFC 8032 §5.1) with the
      ;; edwards25519 group rows (scalarmult, mul-add, map-to-point), the bodies ed25519_module.vs splices into the
      ;; standalone ed25519.wasm, here so program_runtime.vs's rt-crypto-ed25519-* / rt-crypto-sha512 rows call them as
      ;; its SHA-256 and AES rows call sha256.vs and aes.vs — no :require-wasm module, so a program that verifies a
      ;; signature links on the mesh (a merged module's memory refuses the mesh link: boot.vs lk_mesh_sec5, die 79,
      ;; MEASURED 2026-12-08) and reads no ed25519.wasm beside it. Every defn :raw-memory (raw-crypto-body): the rows stage
      ;; every operand and the work region in a kernel/crypto_stage raw region, as the AES rows do, so the K1 build does
      ;; not lower the field arithmetic's loads and stores to ks.vs shim calls. Every symbol `ed_`/`ED_`/`ed25519_`/
      ;; `sha512` prefixed. LAST, after thread_word.vs, so every existing function and global keeps its index.
      (raw-crypto-body sha512/body)
      (raw-crypto-body ed/body)
      ;; tally.vs THE DESCRIPTOR MEMO (P, 2026-12-09): tl_desc's per-thread page memo — its ThreadUnsafe_ globals and
      ;; tl_dm_fill. LAST, after ed25519.vs, so every existing function and global keeps its index.
      tl/memo-body
      ;; tally.vs THE CLASS-15 MEMO (P, 2026-12-09): tl_desc's per-thread memo of its last class-15 answer — four
      ;; ThreadUnsafe_ globals. LAST, after ed25519.vs, so every existing function and global keeps its index.
      tl/c15-memo-body
      ;; thread_word.vs THE KEYWORD'S KEY MEMO's word (P, 2026-12-09): one ThreadUnsafe_ global, k 8 of thw_memo; THE BUILD'S
      ;; WORK RECORDS (2026-12-10); THE METER'S WORD (unit 7, 2026-12-14: thw_meter / thw_meter_set). LAST, after
      ;; ed25519.vs, so every existing function and global keeps its index.
      thw/kkl-body
      ;; tally.vs THE DESCRIPTOR MEMO's entries 4-7 (2026-12-18, EIGHT PAGES): twenty ThreadUnsafe_ globals. LAST, after
      ;; thread_word.vs's kkl-body, so every existing function and global keeps its index.
      tl/memo-body-2
      ;; thread_word.vs THE METER'S CHARGE, ONE CALL (2026-12-19): thw_meter_take, one function and no global. LAST,
      ;; after tally.vs's memo-body-2, so every existing function and global keeps its index.
      thw/meter-take-body
      ;; thread_word.vs THE DATA STACK'S RUNS (2026-12-22): two ThreadUnsafe_ globals and four functions. LAST, after
      ;; meter-take-body, so every existing function and global keeps its index.
      thw/ds-run-body
      ;; thread_word.vs THE KEYWORD'S HASH's word and tally.vs tally_scope_close_body (2026-12-25): one ThreadUnsafe_ global,
      ;; one function. LAST, after ds-run-body, so every existing function and global keeps its index.
      thw/kwh-body
      tl/close-body ]))

(def module-form
  (apply list (cons 'wasm/module module-body)))
