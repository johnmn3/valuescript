(ns caps-ctor-gate-test
  "Phase 1 minting gate (IMPL-PLAN section 2): constructor census over
   src/ outside vs.host.* must be clean. The operator tool is
   toolchain/caps-ctor-check.vs; this test calls the same library."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.caps-ctor-check :as cc]))

(deftest patterns-cover-every-carrier-type
  (testing "each Family A and Family B deftype has the three constructor spellings"
    (is (= 29 (count cc/carrier-types)))
    (is (= (* 3 29) (count (cc/all-patterns))))
    (doseq [t cc/carrier-types]
      (is (some (fn [p] (= p (str "->" t))) (cc/all-patterns)))
      (is (some (fn [p] (= p (str "(" t (str (char 46))))) (cc/all-patterns)))
      (is (some (fn [p] (= p (str t "--vs-new"))) (cc/all-patterns))))))

(deftest host-path-allows-only-vs-host
  (is (true? (cc/host-path? "src/vs/host.vs")))
  (is (true? (cc/host-path? "vs/src/vs/host.vs")))
  (is (true? (cc/host-path? "src/vs/host/wasi.vs")))
  (is (true? (cc/host-path? "src/vs/host/ctor_check.vs")))
  (is (false? (cc/host-path? "src/vs/cap.vs")))
  (is (false? (cc/host-path? "src/vs/hostess.vs")))
  (is (false? (cc/host-path? "src/java/io/File.vs"))))

(deftest scan-text-flags-constructors-not-cdp-fields
  (testing "the three constructor spellings are hits"
    (let [dot (str (char 46))
          arrow (str "(" "->" "DirDescriptor handle)")
          pos (str "(" "DirDescriptor" dot " handle)")
          nw (str "DirDescriptor" "--vs-new")]
      (is (seq (cc/scan-text arrow)))
      (is (seq (cc/scan-text pos)))
      (is (seq (cc/scan-text nw)))))
  (testing "CDP Network.enable is not a constructor reference"
    (is (empty? (cc/scan-text "(call! pg \"Network.enable\")")))))

(deftest src-outside-vs-host-is-clean
  (testing "every listed src/ .vs file is grepped; hits outside vs.host.* fail the gate"
    (let [paths (cc/read-path-list "toolchain/caps-ctor-src-files.txt")
          r (cc/scan-files paths)]
      (is (>= (count paths) 100) (str "expected a src/ list, got " (count paths)))
      (is (= (count paths) (:files r)))
      (is (empty? (:hits r))
          (str "constructor references outside vs.host.*: " (pr-str (:hits r)))))))
