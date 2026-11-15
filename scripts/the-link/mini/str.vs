(ns mini.core)
(defn t [s] (if (.startsWith s "-") (.charCodeAt s 1) (.indexOf s "i")))
