;; aead_module.vs — standalone module wrapper for aead.wasm (built by vs/scripts/kernel-module-build, never
;; committed): sha256.vs + aes.vs + gcm.vs + hkdf.vs bodies in one self-contained (wasm/module …) — its own exported
;; linear memory, no imports, no table, no start function, no data segment — the shape W5 `:require-wasm` takes
;; (aes_module.vs and enc_module.vs import env/memory, which W5 refuses). The kernel splices aes.vs and sha256.vs
;; itself; gcm.vs and hkdf.vs are written to splice beside them (they call only aes_* / sha256_stream_* fns).
;;
;; THE ONE STAND-IN. aes.vs builds its S-box (256 B, a constants table) in a region it claims from alloc.vs
;; (claim_region) and publishes through header slot 476 (AES_SBOX_BASE_OFF). This module carries no allocator:
;; its glue `claim_region` answers the fixed S-box area AEAD_SBOX_AREA in the module's own reserved page — the
;; regex_module.vs precedent (its `re_region_base` pins the engine's bands in the module's memory). aes_sbox_ready
;; still builds the table once and publishes it by CAS; a compiled program is single-threaded (vs/docs/abi.md), and
;; the atomics are valid on this unshared memory (merkle.wasm's crypto_consts_ensure links the same way).
;;
;; MEMORY. [0, 65536) is the module's own: 476 the S-box pointer slot · [1024, 1280) the S-box · [4096, 4352)
;; SHA_W_BASE (the message schedule) · [4352, 4460) SHA_PAD_BASE (the one-shot sha256's stream state) · [4608,
;; 4864) SHA_K_BASE (the round constants, filled on first use). A caller's buffers (keys, IVs, contexts, work
;; blocks, messages) go at 65536 and above. The memory starts at 2 pages (one free 64 KiB page) and grows to at
;; most 32768 pages (2 GiB): a caller that needs more calls aead_grow(delta_pages), which answers the previous size
;; in pages or -1 when refused (memory.grow's own contract).
;;
;; EXPORTS (every public fn of the four bodies): gcm.vs aes_gcm_init / aes_gcm_encrypt / aes_gcm_decrypt /
;; gcm_ghash / gcm_ctx_bytes; hkdf.vs hmac_sha256_cw / hkdf_sha256_extract / hkdf_sha256_expand / hkdf_work_bytes;
;; aes.vs aes_expand_key / aes_encrypt_block (the FIPS-197 KAT surface) / aes_ctr_xor_iv / aes_ctr_xor /
;; aes_keystream_chunk / aes_sbox_ready; sha256.vs sha256 / sha256_stream_*; and aead_grow.

(ns vs.kernel.wasm.aead_module {:vs/lang true}
  (:require [vs.kernel.wasm.sha256 :as sha]
            [vs.kernel.wasm.aes :as aes]
            [vs.kernel.wasm.gcm :as gcm]
            [vs.kernel.wasm.hkdf :as kdf]))

;; The standalone module's own glue (never spliced into the kernel, whose alloc.vs supplies claim_region and grows
;; its memory itself).
(def module-glue
  '[(wasm/global AEAD_SBOX_AREA 1024)
    (wasm/defn- claim_region {:raw-memory true} []
      (wasm/global-get AEAD_SBOX_AREA))
    (wasm/defn aead_grow [delta_pages]
      (wasm/memory-grow delta_pages))])

(def module-form
  (apply list
    (cons 'wasm/module
      (cons '(wasm/memory data 2 32768)
        (cons '(wasm/export "memory" :memory data)
          (reduce into [] [sha/body aes/body gcm/body kdf/body module-glue]))))))
