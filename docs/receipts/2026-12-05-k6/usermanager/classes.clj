(require 'usermanager.main 'clojure.java.io)
(def default-imports (set (vals (ns-imports (create-ns 'scratch-empty)))))
(def fqcn #"\b(?:java|javax|jakarta|org|com|clojure\.lang|sun)\.[a-zA-Z0-9_.$]*\.[A-Z][A-Za-z0-9_$]*")
(defn src-of [ns]
      (let [p (-> (str ns) (.replace "-" "_") (.replace "." "/"))]
           (some #(when-let [r (clojure.java.io/resource (str p %))] (slurp r)) [".clj" ".cljc"])))
(doseq [ns (sort (loaded-libs))
        :when (not (re-find #"^clojure\." (str ns)))]
       (let [imp (->> (vals (ns-imports ns)) (remove default-imports) (map #(.getName ^Class %)))
             txt (or (src-of ns) "")
             fq (map #(.replaceAll ^String % "\\.$" "") (re-seq fqcn txt))]
            (doseq [c (sort (set (concat imp fq)))] (println ns c))))
