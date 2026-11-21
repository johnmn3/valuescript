;; MEASURING AID (not acceptance): a stand-in for the namespace cohost boots stock core.clj into (cohost
;; boot.cljc:20 core-ns). The analyzer's fold gate reads only how a head RESOLVES, so three defs suffice.
(ns cohost.core (:refer-clojure :exclude [reduce map range]))
(def reduce clojure.core/reduce)
(def map clojure.core/map)
(def range clojure.core/range)
