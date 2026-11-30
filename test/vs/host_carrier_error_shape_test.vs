(ns host-carrier-error-shape-test
  "Phase 1 section 1.4: a single error-shape conformance test per carrier
   family. Does not :require vs.host, so carrier compiles stay small;
   fail delegates to vs.host.err/raise."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.wasi]
            [vs.host.frame]))

(defn- mint [ns-sym fn-sym]
  ((deref (ns-resolve ns-sym fn-sym))))

(defn- thrown-data [f]
  (try (f) :no-throw (catch :default e (ex-data e))))

(deftest error-shape-per-carrier-family
  (testing "WASI DirDescriptor no-entry uses the section 1.4 shape"
    (let [d (mint 'vs.host.wasi 'mint-root-dir)
          data (thrown-data (fn [] (cap/stat-at d "missing")))]
      (is (= "wasi:filesystem/types" (:capability data)))
      (is (= "wasi:filesystem/types" (:interface data)))
      (is (= "no-entry" (:code data)))))
  (testing "frame FsDir no-entry uses the section 1.4 shape"
    (let [d (mint 'vs.host.frame 'mint-root-dir)
          data (thrown-data (fn [] (cap/stat-at d "missing")))]
      (is (= "wasi:filesystem/types" (:capability data)))
      (is (= "wasi:filesystem/types" (:interface data)))
      (is (= "no-entry" (:code data))))))
