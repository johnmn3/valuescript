(ns disk-domain (:require [clojure.edn :as edn]))
(def written "{:n 42, :v [1 2 3 [4 5]], :m {\"a\" \"b\", :k :kw}, :s #{:x :y}, :l (1 2 3), :d 2.5, :nested {:deep {:deeper [{:x nil} \"text\"]}}, :big-vec [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 66 67 68 69 70 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85 86 87 88 89 90 91 92 93 94 95 96 97 98 99]}")
(if (= "write" (System/getenv "PT_MODE"))
  (do (reset! (vs.core/runtime-atom) (edn/read-string written)) (println "wrote"))
  (let [v (deref (vs.core/runtime-atom))]
    (println (str "root:" (pr-str v)))
    (println (str "equal:" (= v (edn/read-string written))))))
