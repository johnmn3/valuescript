;; imports.wat — a module that needs its host: it imports a function, so THE LINK cannot merge it into a program
;; (there is no host to supply `env.log`) and the compiler refuses it at its :require-wasm clause. Data for
;; vs/test/vs/wasm_interop_test.vs's refusal check.
(module
  (import "env" "log" (func $log (param i32)))
  (func (export "hello") (call $log (i32.const 1))))
