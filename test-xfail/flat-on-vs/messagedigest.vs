(ns j6.main (:import [java.security MessageDigest]))
(def d (.digest (doto (MessageDigest/getInstance "SHA-256") (.update (byte-array [1 2 3])))))
(println "j6" (alength d))
