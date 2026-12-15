(ns vs.tool.sha256
  "sha256 <file>: the file's sha256, lowercase hex (vs.toolchain.sha256: no box per byte, so a 4 MB generation
   hashes in seconds in one process)" {:vs/lang true}
  (:require [vs.toolchain.sha256 :as h]))

(println (h/hex (slurp (first *command-line-args*))))
