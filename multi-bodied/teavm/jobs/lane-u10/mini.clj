;; Lane U10 miniature: clojure.core/eval in the TeaVM body, on the JVM.
;; The fork's StubPlugin gives the image's ClassLoader.defineClass a thrower:
;;   UnsupportedOperationException "defineClass: no runtime class definition"
;; shadow/ carries clojure.lang.DynamicClassLoader with that same throw (gated on
;; -Dmini.refuse / System property), so Compiler.eval meets the in-image wall.
(defn chain [^Throwable e]
  (loop [e e i 0]
    (when e
      (println "  CAUSE" i (.getName (class e)) "|" (.getMessage e))
      (recur (.getCause e) (inc i)))))
(defn frames [^Throwable e]
  (doseq [f (take 5 (filter #(.startsWith (.getClassName ^StackTraceElement %) "clojure.lang.Compiler")
                            (.getStackTrace e)))]
    (println "  FRAME" (.getClassName f) (.getMethodName f))))
(defn arm [label form]
  (try (println label "OK" (pr-str (binding [*ns* *ns*] (eval form))))
       (catch Throwable e (println label "THREW") (chain e) (frames e))))
(defn arms [tag]
  (println "--" tag)
  (arm "ARM-ENSURE-BARE-NS" (list 'ns (symbol (str "cohost.mini-" tag)) '(:refer-clojure :only [])))
  (arm "ARM-INVOKE-MEMBER" '(fn* [o] (. o toString)))
  (arm "ARM-PLAIN-CALL" '(clojure.core/+ 1 2))
  (arm "ARM-DEF-CONST" '(def mini-k 42)))
(arms "control")
(defn run-refused []
  (System/setProperty "mini.refuse" "true")
  (try (arms "refused") (finally (System/clearProperty "mini.refuse"))))
(run-refused)
