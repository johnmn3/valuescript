;; vs/test/kernel-string-image/mem.wat — the shared memory kernel.wasm imports as env.memory (preloaded as `env`),
;; with the limits the kernel declares (1 page initial, 32,768 maximum).
(module (memory (export "memory") 1 32768 shared))
