(ns u1b-cat4-test
  "U1b category 4 (docs/chicory-selfhost/U1b-BYTE-STRINGS-INVENTORY.md; docs/binary-migration-STATUS.md): the sites B1
   could break, pinned by a test each where the namespace loads without side effects. Under B1, str/index-of and count
   see UTF-16 units in a user namespace while rt-ssub / .charCodeAt / .-length see bytes, and `str` is a text join that
   drops a leading 0x01 byte; the fixes (f399c23850) cut by byte indexes and join bytes verbatim. The expected
   signatures are Python's hmac / base64.urlsafe_b64encode over the UTF-8 of \"héllo\".
   Not here: repl/host.vs marks-feed / err-feed and inspect/blob_broker.vs pct-decode (their namespaces run at load),
   inspect/launch.vs stat-of and vs.http.router's -byte (private) — read in source only (STATUS doc)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.session :as session]
            [vs.browser.serve :as serve]))

(deftest u1b-cat4-session-hmac-0x01-pads
  (testing "a secret beginning `7` (ipad begins 0x01) or `]` (opad begins 0x01): the pads keep their lead byte"
    (is (= "héllo.CWNN2xiJkwDcvVEG3GlrrJymL7BvEIohTbM5o079ChU" (session/sign-value "héllo" "7secret")) "Python hmac")
    (is (= "héllo.MuZW07H0wBBcH4D9ZmccfDPWsynv4mTNNIycotBmQfA" (session/sign-value "héllo" "]key")) "Python hmac")
    (is (= "héllo" (session/unsign-value (session/sign-value "héllo" "7secret") "7secret")))
    (is (= "héllo" (session/unsign-value (session/sign-value "héllo" "]key") "]key")))))

(deftest u1b-cat4-serve-paths
  (testing "dirname / basename cut a non-ASCII path at the right byte"
    (is (= "/tmp/café/ñ" (serve/dirname "/tmp/café/ñ/x.vs")))
    (is (= "x.vs" (serve/basename "/tmp/café/ñ/x.vs")))
    (is (= "ñé.txt" (serve/basename "/tmp/café/ñé.txt")))
    (is (= "/" (serve/dirname "/é")))
    (is (= "" (serve/dirname "é")))))

(deftest u1b-cat1-session-hmac-binary
  (testing "category 1: the HMAC is a binary built by byte joins (no byte strings)"
    (is (binary? (#'vs.session/-hmac-sha256 "7secret" "héllo")))
    (is (= 32 (count (#'vs.session/-hmac-sha256 "7secret" "héllo")))))
  (testing "a key longer than the block (80 bytes of UTF-8) is hashed first"
    (is (= "héllo.5uBWSeoJxwiCDu-MT57J8wyBy15UgapoR6pnecqgpj0"
           (session/sign-value "héllo" (apply str (repeat 40 "ñ")))) "Python hmac")))
