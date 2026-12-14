(ns restamp-skip-test
  "vs build --land skips THE RE-STAMP only when the records check reads stale 0 · doubled 0 with the installed pair as
   the builder of record (vs.toolchain.mintplan/restamp-skip?, toolchain/vs-build.vs restamp!)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.mintplan :as mp]))

(def ok "RECORDS-STAMPS: 54902 stamps over 22436 definitions\nRECORDS-CHECK: definitions 22436 · stale 0 · doubled 0 · layout value 16610 collection 2123 none 1933 · untagged 0 · unpriced 0 · minter 427bca2a7acd79af 18543\n")

(deftest skip-when-already-stamped-by-the-installed-pair
  (is (true? (mp/restamp-skip? ok "427bca2a7acd79af"))))

(deftest no-skip
  (testing "another pair is the builder of record (a new pair was linked)"
    (is (false? (mp/restamp-skip? ok "3d8cfced6b2864da"))))
  (testing "stale records"
    (is (false? (mp/restamp-skip? "RECORDS-CHECK: definitions 22436 · stale 212 · doubled 0 · minter 427bca2a7acd79af 18543\n" "427bca2a7acd79af"))))
  (testing "doubled records"
    (is (false? (mp/restamp-skip? "RECORDS-CHECK: definitions 22436 · stale 0 · doubled 3 · minter 427bca2a7acd79af 18543\n" "427bca2a7acd79af"))))
  (testing "the pair named only as a later minter, not the builder of record"
    (is (false? (mp/restamp-skip? "RECORDS-CHECK: definitions 9 · stale 0 · doubled 0 · minter 3d8cfced6b2864da 8 427bca2a7acd79af 1\n" "427bca2a7acd79af"))))
  (testing "no check line, no pair"
    (is (false? (mp/restamp-skip? "" "427bca2a7acd79af")))
    (is (false? (mp/restamp-skip? ok "")))))
