(ns t)
(defn f [] (eval '(require (quote zz.quoted))))
(require 'zz.real)
(defn g [] (require (quote zz.infn)))
