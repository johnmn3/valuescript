(ns main-requires-kept-test
  "vs.main.compose: the roots' memo and THE REQUIRES KEPT. MEASURED before (2026-12-02 12:38 AM ET, 0e7d1e1c37,
   linux-x86_64): `vs` with no arguments took 2.50-2.69 s to the REPL's prompt with nothing to compile — lib_roots
   computed at every lib_path (its memo key held a lazy seq and was never found again: 38 times a start) and every
   source of the REPL's two programs read whole and scanned for its requires (22 files, every start)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]))

(def root "/.vs-src-test/requires-kept")
(def tree (str root "/tree"))
(def cache (str root "/cache"))
(def front (str root "/front.wasm"))
(def src (str tree "/src/a/b.vs"))
(def kept (str cache "/vs/req/" (str/replace src #"/" "%")))

(defn- fresh! []
  (fs/rm-rf root)
  (fs/mkdirs (str tree "/src/a"))
  (fs/mkdirs cache)
  (fs/write-file front "front-1")
  (fs/write-file src "(ns a.b (:require [a.c :as c] [clojure.string :as str]))\n(defn f [] 1)\n"))

(defn- ctx
  ([] (ctx {}))
  ([more] (c/context tree "/" (merge {"XDG_CACHE_HOME" cache "VS_FRONT" front} more))))

(deftest roots-memo-holds
  (fresh!)
  (let [x (ctx)
        r (c/lib-roots x)
        n (count @(:memo x))]
    (is (= r (c/lib-roots x)))
    (c/lib-roots x)
    (testing "the roots are found again under their key: the memo does not grow"
      (is (= n (count @(:memo x))))))
  (fs/rm-rf root))

(deftest requires-kept
  (fresh!)
  (testing "read from the source, then kept beside the cache under the file's signature"
    (is (= [["a.c" "clojure.string"] ["a.c" "clojure.string"]] (c/ns-requires (ctx) src)))
    (is (str/starts-with? (or (fs/read-text kept) "") "vs-req-v1 ")))
  (testing "another process reads the kept answer, not the source"
    (fs/write-file kept (str/replace (fs/read-text kept) "a.c" "a.kept"))
    (is (= ["a.kept" "clojure.string"] (c/requires-of (ctx) src))))
  (testing "the source rewritten: read again, and kept again"
    (fs/write-file src "(ns a.b (:require [a.d :as d]))\n(defn f [] 22)\n")
    (is (= ["a.d"] (c/requires-of (ctx) src)))
    (is (str/includes? (fs/read-text kept) "a.d")))
  (testing "another front: read again"
    (fs/write-file kept (str/replace (fs/read-text kept) "a.d" "a.kept"))
    (is (= ["a.kept"] (c/requires-of (ctx) src)))
    (fs/write-file front "another front")
    (is (= ["a.d"] (c/requires-of (ctx) src))))
  (fs/rm-rf root))

(deftest requires-not-kept
  (fresh!)
  (testing "no front named by the launcher: nothing kept"
    (is (= ["a.c" "clojure.string"] (c/requires-of (ctx {"VS_FRONT" nil}) src)))
    (is (nil? (fs/read-text kept))))
  (testing "a source outside the tree (a scratch copy): nothing kept"
    (let [out (str root "/scratch.vs")]
      (fs/write-file out "(ns scratch (:require [a.b :as b]))\n")
      (is (= ["a.b"] (c/requires-of (ctx) out)))
      (is (nil? (fs/read-text (str cache "/vs/req/" (str/replace out #"/" "%")))))))
  (fs/rm-rf root))
