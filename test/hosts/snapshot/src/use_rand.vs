(ns use-rand (:require [snap.rand :as p]))
(println :rand (swap! p/seen inc) p/drawn)
