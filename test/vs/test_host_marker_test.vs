;; vs-test-host: native
;; vs-test-timeout: 300
(ns test-host-marker-test
  "`;; vs-test-host: native` in a test file's first 20 lines (src/vs/main/test.vs marker-host): `vs test` starts that file with
   the vs.host bridge on, so it can start programs, as this file does. Every other file runs without a host, where an op is
   refused by name (hi_net_refused_test.vs, host_check_world_test.vs); one that needed a host is walled, and told of the line."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.host :as h]))

(def fixtures "test/fixtures/test-host")

(deftest a-file-with-the-line-starts-programs
  (is (h/serves? :proc))
  (is (= [3 "out\n" "err\n"]
         ((juxt :exit :out :err) (h/proc-run ["sh" "-c" "echo out; echo err >&2; exit 3"] {:in :null :out :capture :err :capture}))))
  (testing "a relative name is the same file to the test and to the program it starts"
    (let [p (str fixtures "/no_line_test.vs")]
      (is (= (slurp p) (:out (h/proc-run ["cat" p] {:in :null :out :capture})))))))

(deftest a-file-without-it-is-walled-and-one-with-another-value-fails
  (let [r (h/proc-run ["bin/vs" "test"] {:env {"VS_TEST_DIR" fixtures "VS_TEST_LEGS" "0"} :in :null :out :capture :err :capture})
        [bad walled summary] (str/split-lines (:out r))]
    (is (= 1 (:exit r)))
    (is (= "  FAIL(line 1, `;; vs-test-host: jvm`: the one value is `;; vs-test-host: native`) bad_line_test.vs" bad))
    (is (str/starts-with? (str walled) "  WALLED(run: ") walled)
    (is (str/includes? (str walled) "no host serves op family :proc") walled)
    (is (str/ends-with? (str walled) (str "; `vs test` runs a file without a host; the line `;; vs-test-host: native` in its first 20 lines"
                                         " gives it one) no_line_test.vs")) walled)
    (is (= "VS-TEST: files=2 pass=0 fail=1 walled=1" summary))))
