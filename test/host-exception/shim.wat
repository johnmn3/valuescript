;; vs/test/host-exception/shim.wat — THE THROWING EMBEDDER, in WAT (no JavaScript). `run` patches a compiled guest's
;; `wasi_snapshot_preview1.path_open` or `.proc_exit` import to the same-length module `shim_snapshot_preview1` and
;; preloads this module under that name, so the guest's call lands here.
;;
;;   path_open  THROWS its own tag: an exception foreign to the guest (not the guest's one tag) — the class of a JS
;;              exception a JS embedder's import throws through a V8 guest (the spike's local-workerd repro, D2d).
;;   proc_exit  THROWS the exit sentinel carrying the code — node:wasi's returnOnExit: the embedder's start()
;;              catches the sentinel at the top and answers the code (driver.wat plays that start()).
(module
  (tag $host_error (export "host_error") (param i32))
  (tag $exit_sentinel (export "exit_sentinel") (param i32))
  (func (export "path_open") (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)
    (throw $host_error (i32.const 5)))
  (func (export "proc_exit") (param $code i32)
    (throw $exit_sentinel (local.get $code))))
