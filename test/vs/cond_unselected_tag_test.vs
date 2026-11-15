(ns cond-unselected-tag-test
  "A tagged literal inside a reader-conditional branch the reader does not select is not applied: `#js [1 2]` in a
   `:cljs` branch, or a tag no reader knows, reads as nothing when a ValueScript (a :clj-feature) source is read —
   Clojure binds *suppress-read* while it reads a branch it does not take (LispReader.ConditionalReader), so the
   tag's reader never runs.

   JVM Clojure 1.12.0 (measured 2026-10-17 ET, this file as a .cljc under `clojure -M`): every assertion holds.

   MEASURED on the landed builder (main a4d410914, 2026-10-17 ET): the compile stops at the read, `X 1 0 … #js is not
   supported (no JavaScript host on this runtime)` — vs-cond-result (reader.vs) reads every branch with its tags live
   before vs-cond-select picks one, and vs-read-tagged refuses #js outside the cljs dialect. Found running eve's CLJC
   on VS: eve's alloc.cljc and map.cljc hold `#js [...]` in their `#?(:cljs …)` branches."
  (:require [clojure.test :refer [deftest is]]))

(def picked #?(:cljs #js [1 2] :default [1 2]))
(def spliced [0 #?@(:cljs [#js {:a 1}] :default [3])])
(def unknown-tag #?(:cljs #no.such/tag 7 :clj 8))

(deftest an-unselected-branchs-tag-is-not-applied
  (is (= [1 2] picked))
  (is (= [0 3] spliced))
  (is (= 8 unknown-tag)))
