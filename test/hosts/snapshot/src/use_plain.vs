(ns use-plain (:require [snap.plain :as p]))
(println :plain (swap! p/seen inc) (get p/table 1999))
