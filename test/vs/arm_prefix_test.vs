(ns arm-prefix-test
  (:require [clojure.test :refer [deftest is]]))

;; THE PROGRAM-RUNTIME'S ARM FAMILIES RESOLVE IN A USER NAMESPACE (analyzer.vs unknown-alias?). `wasi/…` and `mmap/…`
;; are no aliases: they are program legs (prog:wasi/<op>/<n>, prog:mmap/<op>/<n>) a program calls by that prefix.
;; UP1 finish unit 6 refuses, in a user namespace, a one-segment prefix nothing names ("No such namespace"). MEASURED
;; before (the six-the bake): the aegis broker program's (wasi/fd-read 0 65536) answered every request 500
;; "No such namespace: wasi", and vs/test/vs/eve_disk_test.vs (which pins the mmap arms) walled "No such namespace: mmap".
;; The values are the arms' own (program_runtime.vs, the WASI arms): an errno for a failed call, 31 for a directory read.

(deftest the-wasi-arms-resolve-in-a-user-namespace
  (is (= 44 (wasi/path-filestat "no-such-file-arm-prefix-test")) "a missing path: WASI's ENOENT")
  (is (= 31 (wasi/path-read ".")) "a directory answers 31 before any read")
  (is (number? (wasi/fd-filetype 1)) "stdout's filetype"))
