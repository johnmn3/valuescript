(ns caps-ctor-check-tool
  "CLI for the Phase 1 constructor-grep gate (IMPL-PLAN section 2).
   Usage: VS_ENGINE=wasmtime bin/vs toolchain/caps-ctor-check.vs
   Reads toolchain/caps-ctor-src-files.txt (src/ .vs paths) and prints
   hits outside vs.host.*, or 'caps-ctor-check: clean' and exits 0."
  (:require [vs.toolchain.caps-ctor-check :as cc]))

(def default-list "toolchain/caps-ctor-src-files.txt")

(let [paths (cc/read-path-list (or (first *command-line-args*) default-list))
      r (cc/scan-files paths)]
  (if (empty? (:hits r))
    (do (println (str "caps-ctor-check: clean files=" (:files r)))
        (flush))
    (do (doseq [h (:hits r)]
          (println (str "HIT " (:path h) " " (:pattern h))))
        (println (str "caps-ctor-check: hits=" (count (:hits r))
                      " files=" (:files r)))
        (flush)
        (throw (ex-info "caps-ctor-check: constructor references outside vs.host.*"
                        r)))))
