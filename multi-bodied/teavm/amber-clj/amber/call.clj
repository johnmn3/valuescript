(ns amber.call
  (:gen-class))

(defn -main [& _]
  (println (str "AMBER=" (AmberProbe/take (Box. (int 7))))))
