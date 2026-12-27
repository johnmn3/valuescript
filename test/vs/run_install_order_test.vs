(ns run-install-order-test
  "What `vs run` installs ahead of a program's source (vs.toolchain.session run-installs, asked by vs.main.run): the
   fresh fn definitions alone. A record with a value module (`kind=2`) runs code at its load, so it compiles at its own
   place in the source. MEASURED before (2026-12-22 ET, pair f5e58ef8e00f64db): a library's (defprotocol Zone …)
   (defrecord Block … Zone …) stopped `vs run` at `RUN-TRIP form 9393 throw … swap: not an atom`, and a library's
   (defmulti kind …) (defmethod kind :a …) (def answer (kind :a)) at `RUN-TRIP form 9390 throw … Attempting to call
   unbound fn: #'ordlib.multi/kind--vs-dispatch`: installed by name, Block before Zone and answer before kind."
  (:require [clojure.test :refer [deftest is]]
            [vs.main.fs :as fs]
            [vs.toolchain.session :as ses]))

(def root (str (or (System/getenv "TMPDIR") "/tmp") "/run-install-order-test-" (System/currentTimeMillis)))

(defn- put-record! [nm mods]
  (let [d (str root "/shapes/" nm)]
    (fs/mkdirs d)
    (spit (str d "/record") (str "vs-record 1\nname shapes/" nm "\nsource shapes.vs\nspan sha256:00 4\n" mods))))

(deftest only-fn-definitions-are-installed
  (put-record! "area" "module fn fn.wasm sha256:00 4 kind=1\nmodule meta meta.wasm sha256:00 4 kind=0\n")
  (put-record! "block" "module value value.wasm sha256:00 4 kind=2\nmodule meta meta.wasm sha256:00 4 kind=0\n")
  (put-record! "both" "module fn fn.wasm sha256:00 4 kind=1\nmodule value value.wasm sha256:00 4 kind=2\n")
  (put-record! "__form3" "module meta meta.wasm sha256:00 4 kind=0\n")
  (let [[order infos] (ses/collect root ["shapes"])]
    (is (= 4 (count order)))
    (is (= [false true true] (mapv (fn [n] (:value? (get infos n))) ["shapes/area" "shapes/block" "shapes/both"])))
    (is (= ["shapes/area"] (ses/run-installs {:infos infos :fresh order}))))
  (fs/rm-rf root))
