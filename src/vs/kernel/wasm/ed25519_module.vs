;; ed25519_module.vs — standalone module wrapper for ed25519.wasm (built by vs/scripts/kernel-module-build, never
;; committed): sha512.vs + ed25519.vs bodies in one self-contained (wasm/module …) with its own exported linear
;; memory and NO imports, no table, no start function, no data segment — the shape W5 `:require-wasm` merges into a
;; compiled program (src/aegis/ed25519.vs, ns aegis.ed25519, binds it). Unlike the kernel bodies it carries one
;; export of its own, `mem_ensure`.
;;
;; The module is layout-agnostic: every export takes absolute offsets, and the work region of an Ed25519 operation
;; (ED25519_WORK_BYTES = 4352) or of a SHA-512 (SHA512_STATE_BYTES = 848) is the caller's, so the caller lays out the
;; memory (the facade's layout is in its header). Exports:
;;   ed25519_public_key(seed, out, w) · ed25519_sign(seed, msg, len, out, w) · ed25519_verify(pub, msg, len, sig, w)
;;   ed25519_scalarmult(s, pt, out, w) · ed25519_mul_add(a, pa, b, pb, out, w) (the ring signature's group rows)
;;   ed25519_map_to_point(u0, u1, out, w, s) (hash-to-curve's Elligator 2 maps, the sum and the cofactor)
;;   sha512(msg, len, out, st) · sha512_stream_init / update / final
;;   mem_ensure(n) → 1 when the memory now holds at least n bytes (grown as needed), 0 when it cannot grow
;;
;; The memory starts at 1 page (64 KiB) and is not shared (W5 refuses a shared memory); the bodies use no atomics.

(ns vs.kernel.wasm.ed25519_module {:vs/lang true}
  (:require [vs.kernel.wasm.sha512 :as sha512]
            [vs.kernel.wasm.ed25519 :as ed]))

;; the memory's own glue: grow to hold n bytes (n ≤ 2^32 − 2^16)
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

(def module-form
  (apply list
    (cons 'wasm/module
      (cons '(wasm/memory data 1)
        (cons '(wasm/export "memory" :memory data)
          (reduce into [] [sha512/body ed/body mem-glue]))))))
