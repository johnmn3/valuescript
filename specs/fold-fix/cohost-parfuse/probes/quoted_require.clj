;; clj-kondo/ignore reason: this probe's subject is quoted require forms; the
;; namespace name `t` and the path/name mismatch are the fixture — its vars are
;; consumed by name (t/f, t/g) by the probe that loads this file by path.
#_{:clj-kondo/ignore [:namespace-name-mismatch]}
(ns t)
(defn f [] (eval '(require (quote zz.quoted))))
(require 'zz.real)
(defn g [] (require (quote zz.infn)))
