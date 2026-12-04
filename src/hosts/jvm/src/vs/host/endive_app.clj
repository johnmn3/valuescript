(ns vs.host.endive-app
  "The runnable app jar's entry (docs/release/DISTRIBUTION.md, R4 shape c): `java -jar app.jar` runs the jar's own leg
   on Endive's JIT through the W7 runner (vs.host.endive-jit/run-jar), its `_start` under WASI preview1, the JIT's
   output in the tier-2 cache at $VS_JIT_CACHE, else $XDG_CACHE_HOME/vs/jit, else ~/.cache/vs/jit. `vs dist jvm`
   builds the jar (vs.host.endive-uber): this namespace AOT-compiled, the runner, Clojure and Endive inside, the leg
   and its META-INF/vs/caps.edn beside them. The guest's stdout is this process's stdout and its exit code is the
   process's. `VS_JIT_TRACE=1` prints the runner's hit or miss line on stderr."
  (:require [vs.host.endive-jit :as ej])
  (:gen-class))

(defn- cache-dir []
  (or (System/getenv "VS_JIT_CACHE")
      (when-let [x (System/getenv "XDG_CACHE_HOME")] (str x "/vs/jit"))
      (str (System/getProperty "user.home") "/.cache/vs/jit")))

(defn- own-jar []
  (-> (Class/forName "vs.host.endive_app") .getProtectionDomain .getCodeSource .getLocation .toURI java.io.File. .getPath))

(defn -main [& _args]
  (let [code (try
               (let [r (ej/run-jar (own-jar) (cache-dir) {:run-export "_start"})]
                 (print (or (:stdout r) "")) (flush)
                 (binding [*out* *err*]
                   (print (or (:stderr r) ""))
                   (when (= "1" (System/getenv "VS_JIT_TRACE")) (println (str "endive-app: " (name (:cache r)) " " (:key r))))
                   (flush))
                 (or (:exit r) 0))
               (catch clojure.lang.ExceptionInfo e
                 (binding [*out* *err*] (println (str "endive-app: " (ex-message e))))
                 (if (= :outside-grant (:code (ex-data e))) 3 1)))]
    (shutdown-agents)
    (System/exit (int code))))
