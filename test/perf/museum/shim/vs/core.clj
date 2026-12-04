(ns vs.core
    "JVM stand-in for the two vs.core instrumentation calls the museum's probes make, so the same .vs file runs
   unchanged on JVM Clojure for the reference hash. Allocation counts are VS-only: the JVM reports none.")

(defn start-alloc-tracking
      "no-op on the JVM"
      []
      nil)

(defn stop-alloc-tracking
      "no allocation records on the JVM"
      []
      [])
