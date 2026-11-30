(ns mini.core
  "Miniature many-body library (IMPL-PLAN §4.2). The VS/ClojureScript face of the fixture.
   Sister legs live beside this file: java/mini/TimeFiles.java, py/mini_paths.py, go/minihttp/minihttp.go.")

(defn stamp
  "a placeholder the VS-only app calls; sister legs supply the real time/path/http work"
  []
  :mini.core/ok)
