(ns basecompare.shim
  "build.sh entry point for the Java base-compare probes. Delegates to
   ProbeMain so one small module carries steps A and B."
  (:gen-class))

(defn -main [& args]
  (ProbeMain/main (into-array String args)))
