(ns snap.file)
(def path (System/getenv "SNAP_FILE"))
(def text (try (slurp path) (catch Exception _ "none")))
