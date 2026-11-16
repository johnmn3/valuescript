(ns ladder.shim
  "build.sh entry point for the Java ladder probes. Delegates to
   ProbeMain so one small module carries rungs A and B."
  (:gen-class))

(defn -main [& args]
  (ProbeMain/main (into-array String args)))
