(ns use
  (:require [num.both :as both]
            [num.plain :as plain]))

(println (both/measure) (both/measure 1 2))
