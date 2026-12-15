;; vs-test-timeout: 180
(ns install-objs-test
  "vs.toolchain.install-objs (Release R5 installers): the launcher's cache key, the host of a built object, where an
   installer ships its native object (the launcher's in-place prebuilt lookup, <I>/toolchain/aot/prebuilt/<key>/<HOST>/
   module.so) and vs-install check's verification of it. The expected keys were computed outside this tree with
   sha256sum over the cache law's text."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.install-objs :as objs]))

(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(def k-plain "cc849f7e1014c2a611b224155b29b09dc83b391b1843b8720159a1771347ad83")
(def k-named "26941e32ef3df9d43438b8eb25519aa850ec328bea1854b204095128e8fd8827")

(deftest the-key-is-the-launchers-cache-law
  (testing "unnamed: sha256(toolchain:<id>\\nmodule:<sha256 of the module>\\n)"
    (is (= k-plain (objs/key-of "abc" "W" nil))))
  (testing "named: the names file's sha256 joins the key"
    (is (= k-named (objs/key-of "abc" "W" "N"))))
  (testing "another toolchain id or module is another key"
    (is (not= k-plain (objs/key-of "abd" "W" nil)))
    (is (not= k-plain (objs/key-of "abc" "X" nil)))))

(deftest the-host-of-a-built-object
  (is (= "linux-x86_64" (objs/host-of-object "/c/vs/aot/d769/linux-x86_64.174fde3f/module.so")))
  (is (= "darwin-aarch64" (objs/host-of-object "/a/prebuilt/d769/darwin-aarch64/module.so")))
  (is (nil? (objs/host-of-object "/a/b/c.so")))
  (is (nil? (objs/host-of-object "module.so"))))

(deftest the-object-ships-at-the-launchers-lookup-path
  (testing "toolchain/aot/prebuilt/<key>/<host>/module.so, the path vs-aot.c reads in place under VS_AOT_DIR"
    (is (= (str "toolchain/aot/prebuilt/" k-plain "/linux-x86_64/module.so") (objs/prebuilt-rel k-plain "linux-x86_64"))))
  (testing "the INSTALL.edn row: host, path, sha256 and size of the shipped object"
    (is (= {:host "linux-x86_64" :path (objs/prebuilt-rel k-plain "linux-x86_64")
            :sha256 "efc7d8331b43d049442a40dd20e6314709fd079c978fc2df690e43a7c12f27f9" :bytes 3}
           (objs/prebuilt-row k-plain "linux-x86_64" "OBJ")))))

(def row (objs/prebuilt-row k-plain "linux-x86_64" "OBJ"))
(defn- reader [m] (fn [rel] (get m rel)))

(deftest vs-install-check-verifies-the-shipped-object
  (testing "present, at the path for the recomputed key, with its sha256 and size: no problem"
    (is (= [] (objs/prebuilt-problems row k-plain (reader {(:path row) "OBJ"})))))
  (testing "an installer that ships no object (older installers) is not a problem"
    (is (= [] (objs/prebuilt-problems nil k-plain (reader {})))))
  (testing "absent"
    (is (has-sub (first (objs/prebuilt-problems row k-plain (reader {}))) "is absent")))
  (testing "other bytes"
    (is (has-sub (first (objs/prebuilt-problems row k-plain (reader {(:path row) "OBX"}))) "sha256 is not INSTALL.edn's")))
  (testing "a key the module no longer gives (the module or toolchain changed): not at the lookup path"
    (is (has-sub (first (objs/prebuilt-problems row k-named (reader {(:path row) "OBJ"}))) "not at the launcher's lookup path")))
  (testing "a row moved to another host's directory than it names"
    (is (has-sub (first (objs/prebuilt-problems (assoc row :host "darwin-aarch64") k-plain (reader {(:path row) "OBJ"})))
                 "not at the launcher's lookup path"))))

(deftest first-run-matches-the-native-prebuilt-row
  (let [prow (objs/prebuilt-row k-plain "linux-x86_64" "OBJ")]
    (testing "with a shipped prebuilt object: the prebuilt tier, no cc"
      (is (= "on this host and toolchain: the launcher's in-place prebuilt, no cc" (objs/first-run prow)))
      (is (not= "tier 2: the host's cc" (objs/first-run prow))))
    (testing "without one: tier 2, the host's cc"
      (is (= "tier 2: the host's cc" (objs/first-run nil))))
    (testing "the manifest text vs-install writes: :native :first-run is pr-str of the same decision as :prebuilt"
      (let [m (read-string (str "{:native {:first-run " (pr-str (objs/first-run prow)) " :prebuilt " (pr-str prow) "}}"))
            n (read-string (str "{:native {:first-run " (pr-str (objs/first-run nil)) "}}"))]
        (is (= (objs/first-run (get-in m [:native :prebuilt])) (get-in m [:native :first-run])))
        (is (= (objs/first-run (get-in n [:native :prebuilt])) (get-in n [:native :first-run])))))))
