;; reflect_count.clj — load every eve.flat namespace under *warn-on-reflection* in a fresh JVM and count the
;; "Reflection warning" lines the compiler prints for files under eve/flat (and eve/flat.cljc), by file.
(require '[clojure.string :as str])
(def nses '[eve.flat eve.flat.contract eve.flat.source eve.flat.chunk eve.flat.check eve.flat.column eve.flat.container
            eve.flat.image eve.flat.build eve.flat.place eve.flat.sio eve.flat.sister eve.flat.freeze eve.flat.io
            eve.flat.stream eve.flat.transfer eve.flat.transit eve.dataset.batch])
(def sw (java.io.StringWriter.))
(def failed (atom []))
(binding [*warn-on-reflection* true
          *err* (java.io.PrintWriter. sw true)]
  (doseq [n nses]
    (try (require n)
         (catch Throwable t (swap! failed conj [n (.getName (class t)) (str/replace (str (.getMessage t)) #"\n" " ")])))))
(let [lines (str/split-lines (str sw))
      refl (filter #(str/starts-with? % "Reflection warning, ") lines)
      flat (filter #(re-find #"^Reflection warning, eve/(flat[/.]|dataset/batch)" %) refl)
      by-file (frequencies (map #(second (re-find #"^Reflection warning, ([^:]+):" %)) flat))]
  (println "REFLECT java" (System/getProperty "java.version") "clojure" (clojure-version))
  (println "REFLECT namespaces loaded" (- (count nses) (count @failed)) "of" (count nses) "failed" (pr-str @failed))
  (println "REFLECT total reflection warnings printed (all files):" (count refl))
  (println "REFLECT warnings in eve/flat*.cljc + eve/dataset/batch.cljc:" (count flat))
  (doseq [[f c] (sort-by (comp - val) by-file)] (println "REFLECT  " c f))
  (doseq [l flat] (println "RW" (subs l (count "Reflection warning, ")))))
(shutdown-agents)
(System/exit 0)
