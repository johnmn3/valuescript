;; gaps: TS-U6.11
(ns vsm-vendor-test
  "U6 step 1 (docs/type-system/U6-vsm-model.md §2.1, §3): ansatz is vendored under vendor/ansatz/, pinned by commit the
   way eve is (deps.edn :cohost/vendor, vendor/eve/PIN; docs/build.md 'The vendored eve'). Red today: deps.edn has no
   replikativ/ansatz entry and vendor/ansatz/ does not exist. NEGATIVE: the EPL clj-core module is not carried, and the
   kernel's javac output (vendor/ansatz/classes/) is ignored, never tracked."
  (:require [clojure.edn :as edn]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(def sha "1611f9a4c1705ad8c74dc96625c74a683ed25a72")

(defn- exists? [p] (.exists (java.io.File. p)))

(defn- pin-field
  "the value of a `<key> <value>` header line of vendor/ansatz/PIN"
  [k]
  (some (fn [l] (when (str/starts-with? l (str k " ")) (subs l (inc (count k)))))
        (str/split-lines (slurp "vendor/ansatz/PIN"))))

(deftest ansatz-is-pinned-in-deps-edn
  (let [e (get-in (edn/read-string (slurp "deps.edn")) [:cohost/vendor 'replikativ/ansatz])]
    (is (= "https://github.com/replikativ/ansatz" (:git/url e)))
    (is (= sha (:git/sha e)))
    (is (= "vendor/ansatz" (:dest e)))
    (is (every? (set (:paths e)) ["src" "src-java" "resources" "tools/lean-replay" "deps.edn" "LICENSE" "NOTICE"]))))

(deftest the-pin-names-the-commit
  (is (= "replikativ/ansatz" (pin-field "lib")))
  (is (= sha (pin-field "commit"))))

(deftest it-is-apache-2
  (is (str/includes? (slurp "vendor/ansatz/LICENSE") "Apache License"))
  (is (str/includes? (slurp "vendor/ansatz/NOTICE") "Apache License, Version 2.0")))

(deftest the-kernel-and-lean-replay-are-vendored
  (is (exists? "vendor/ansatz/src-java/ansatz/kernel/TypeChecker.java"))
  (is (exists? "vendor/ansatz/src/ansatz/clj_model.clj"))
  (is (exists? "vendor/ansatz/tools/lean-replay/Main.lean"))
  (is (exists? "vendor/ansatz/resources/ansatz/init-medium.ndjson.gz")))

;; ── NEGATIVE: what is not carried
(deftest the-epl-module-is-not-vendored
  (is (not (exists? "vendor/ansatz/modules"))))

(deftest the-class-files-are-ignored
  (is (some #{"vendor/ansatz/classes/"} (map str/trim (str/split-lines (slurp ".gitignore"))))))
