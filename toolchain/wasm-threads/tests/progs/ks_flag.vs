(ns ks-flag
  "L05 C12 (T14): worker instances see the keystream enable flag. The flag lives in a header cell every thread shares
   (ks.vs KS_ENABLED_OFF) and each instance MIRRORS it into its own global KS_ON_G (wasm globals are per instance), so a
   worker must sync the mirror when it starts (ks.vs ks_sync; transform.py calls it at the globals-image adopt when the
   program link exports it). Main enables the keystream before the first spawn; a worker reports the flag. Expected:
   `main= 1`, `worker= 1`, and the transform's sidecar says the adopt syncs (`ks_sync: true`).
   STOPPED (L05 C12) until the operator ruled; ruled 2026-10-13 (build it now) and wired in source by the
   L14 C7 unit: core.vs carries the prog--js--kr-ks_* rows, boot.vs lk_host_roots roots the four kernel
   functions and a program link exports ks_sync. The row stays XFAIL until a bake carries that wiring --
   the harness compiles with the committed builder, on which `js/kr.ks_enable` / `js/kr.ks_enabled` still
   trip at run time (RUN-TRIP js/kr.ks_enabled, measured 2026-10-13) and the link exports no ks_sync."
  (:require [vs.thread :refer [thread-future thread-join]]))
(println "main=" (do (js/kr.ks_enable 1024) (js/kr.ks_enabled)))
(println "worker=" (thread-join (thread-future (fn [] (js/kr.ks_enabled)))))
