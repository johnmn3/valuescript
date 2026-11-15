(ns storage-ops-page
  "L14 C16 (G4), the op family alone (vs.host opfs / idb, served by the page host dom.js — no tier, no page store): the
   first load writes one text through the family the host announces (`OPS:wrote opfs|idb`); after a reload the program
   reads it back and lists the store (`OPS:read <text> <names>`). persistence_test.cjs drives it with and without OPFS."
  (:require [vs.host :as host]))

(let [opfs? (host/serves? :opfs)
      prev (if opfs? (host/opfs-read "ops.txt") (host/idb-get "vs_ops" "k"))]
  (if (nil? prev)
    (do (if opfs? (host/opfs-write "ops.txt" "hello-opfs") (host/idb-put "vs_ops" "k" "hello-idb"))
        (println (str "OPS:wrote " (if opfs? "opfs" "idb"))))
    (println (str "OPS:read " prev " " (pr-str (if opfs? (host/opfs-list) (host/idb-keys "vs_ops")))))))
