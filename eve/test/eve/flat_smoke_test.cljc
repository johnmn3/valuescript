(ns eve.flat-smoke-test
  "The all-hosts flat smoke (dev/flat-smoke.sh runs this one namespace
   through every host's own runner, 60 s per host): the smallest set of
   rows that convicts a host where chunk, flat, or eve is broken —
   construction outside a domain (the sister funnel every eve-deftype
   constructor now takes), an atom deref of a flat value, and a chunk
   pack/open roundtrip. Chunk is resolved at runtime, never required
   statically: a host where chunk does not load fails that row as data
   instead of failing the whole namespace's load, so the verdict line
   always says which layer broke."
  (:require [clojure.test :refer [deftest is]]
            [eve.array :as e]
            [eve.atom :as ea]
            [eve.dataset :as ds]))

(deftest construction-outside-a-domain-produces-flat
  (let [a (e/eve-array :int32 [10 20 30])]
    (is (= 3 (count a))))
  (let [d (ds/dataset {:qty (e/eve-array :int32 [100 200 300])})]
    (is (ds/dataset? d))
    (is (= 3 (ds/row-count d)))))

(deftest atom-deref-of-a-flat-value
  (let [a (ea/atom (ds/dataset {:qty (e/eve-array :int32 [1 2 3])}))]
    (is (ds/dataset? @a))
    (is (= 3 (ds/row-count @a)))))

(deftest chunk-pack-open-roundtrip
  (let [resolve-chunk (fn [sym]
                        (try (requiring-resolve sym)
                             (catch #?(:cljs :default :cljd dynamic :cljr Exception :lpy python/BaseException :clje _ :glj go/any :jank jank.runtime.object_ref :default Throwable) _ nil)))
        pack (resolve-chunk 'eve.flat.chunk/pack)
        open (resolve-chunk 'eve.flat.chunk/open)
        chunk-bytes (resolve-chunk 'eve.flat.chunk/chunk-bytes)]
    (is (some? pack) "eve.flat.chunk does not load on this host")
    (when pack
      (let [v {:a [1 2 3] :b "x"}
            bs (chunk-bytes (pack v))]
        (is (= (seq bs) (seq (chunk-bytes (pack (open bs)))))
            "pack/open/pack is not byte-stable")))))
