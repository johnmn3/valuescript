;; digest_module.vs — standalone module wrapper for digest.wasm (built by vs/scripts/kernel-module-build, never
;; committed): the kernel's sha256.vs and xxhash.vs bodies, verbatim, plus sha512.vs, in one self-contained
;; (wasm/module …) with its own exported linear memory and NO imports, no table, no start function, no data segment —
;; the shape W5 `:require-wasm` merges into a compiled program (src/aegis/kernel_digest.vs, ns aegis.kernel-digest,
;; binds it). The kernel build splices sha256.vs and xxhash.vs into kernel.vs itself; nothing here changes them.
;;
;; Exports (absolute offsets into the module's memory):
;;   sha256(msg, len, out)              the 32-byte digest at out (and sha256_stream_init / update / zeros / final)
;;   xxh3_128(msg, len, out)            the 16-byte xxHash3-128, big-endian (high 64 bits first), at out
;;   sha512(msg, len, out, st)          the 64-byte digest at out; st: a caller-owned 848-byte state block (and the
;;                                      sha512_stream_* doors)
;;   mem_ensure(n) → 1 when the memory now holds at least n bytes (grown as needed), 0 when it cannot grow
;;
;; THE BODIES' FIXED BANDS in this memory — a caller must keep its own bytes out of them:
;;   [2048, 2176)    the alloc glue's fixed band: xxh3_128's 128-byte class-5 workspace (see THE STAND-INS below)
;;   [4096, 4864)    sha256.vs: SHA_W_BASE (the schedule), SHA_PAD_BASE (the one-shot's stream state), SHA_K_BASE
;;   [13312, 13596)  xxhash.vs: XXH_SECRET_BASE (the kSecret, written once), the accumulators, XXH_INIT_FLAG
;; Below 4096, between them, and from 16384 up is free. These bands are the kernel bodies' own single-thread
;; workspace (their headers' threading TODOs); in this module the memory is the module's own and the program that
;; merges it is single-threaded. xxhash's init guard is an atomic compare-and-swap on a non-shared memory — valid
;; (the threads proposal allows atomics on an unshared memory) and THE LINK rewrites atomics' memory immediates.
;;
;; THE STAND-INS. xxhash.vs's xxh3_128 claims its per-call workspace from the slab allocator —
;; (alloc_block 5), freed by (free_block_off ws) on every exit path. This module carries no allocator,
;; so its glue answers both from the fixed band above: xxh3_128 is the pair's only caller in the spliced
;; bodies, it never re-enters, and the module is single-threaded, so one outstanding claim is the whole
;; contract — the aead_module.vs claim_region precedent (a fixed area in the module's own memory).
;;
;; The memory starts at 1 page (64 KiB) and is not shared (W5 refuses a shared memory).

(ns vs.kernel.wasm.digest_module {:vs/lang true}
  (:require [vs.kernel.wasm.sha256 :as sha]
            [vs.kernel.wasm.xxhash :as xx]
            [vs.kernel.wasm.sha512 :as sha512]))

;; the memory's own glue: grow to hold n bytes (n ≤ 2^32 − 2^16) — the same glue as ed25519_module.vs
(def mem-glue
  '[(wasm/defn mem_ensure [n]
      (wasm/let [have :- :i32 (wasm/memory-size)
                 need :- :i32 0]
        (wasm/when (wasm/>u n -65536) (wasm/return 0))
        (wasm/set! need (wasm/shr-u (wasm/+ n 65535) 16))
        (wasm/when (wasm/>u need have)
          (wasm/when (wasm/< (wasm/memory-grow (wasm/- need have)) 0)
            (wasm/return 0)))
        1))])

;; The standalone module's own allocator stand-ins (never spliced into the kernel, whose alloc.vs
;; supplies the real pair): xxh3_128's one 128-byte class-5 workspace claim, served from a fixed band.
;; Since wave 8 xxh3_128 takes its workspace from thread_word.vs thw_xxh_ws (the kernel's per-thread
;; block) rather than claiming one per call; this module has no thread_word.vs, so thw_xxh_ws is a
;; stand-in too, answering the same fixed band (one thread, no re-entry: the contract above holds).
;; alloc_block / free_block_off stay for any body that still claims.
(def alloc-glue
  '[(wasm/global XXH_WS_BASE 2048)
    (wasm/defn alloc_block [class_idx]
      (wasm/global-get XXH_WS_BASE))
    (wasm/defn free_block_off [off]
      (wasm/let [rc :- :i32 1]
        rc))
    (wasm/defn thw_xxh_ws []
      (wasm/global-get XXH_WS_BASE))])

(def module-form
  (apply list
    (cons 'wasm/module
      (cons '(wasm/memory data 1)
        (cons '(wasm/export "memory" :memory data)
          (reduce into [] [sha/body xx/body sha512/body mem-glue alloc-glue]))))))
