(ns k6-base64-test
  "K6: java.util.Base64 against RFC 4648 §10's vectors, the URL alphabet, withoutPadding, and the basic decoder's
   refusals. MEASURED before (2026-12-17, usermanager's record stream): java.util.Base64/getEncoder and getDecoder had no
   class file; ring.util.codec's base64-encode, which ring's cookie session store seals every session with, calls them."
  (:require [clojure.test :refer [deftest is]])
  (:import [java.util Base64]))

(deftest rfc-4648-vectors
  (let [e (Base64/getEncoder) d (Base64/getDecoder)]
    (doseq [[p c] [["" ""] ["f" "Zg=="] ["fo" "Zm8="] ["foo" "Zm9v"] ["foob" "Zm9vYg=="] ["fooba" "Zm9vYmE="]
                   ["foobar" "Zm9vYmFy"]]]
      (is (= c (.encodeToString e (.getBytes p))))
      (is (= c (String. (.encode e (.getBytes p)))))
      (is (= p (String. (.decode d c)))))))

(deftest alphabets-padding-refusals
  (is (= "-_8" (.encodeToString (.withoutPadding (Base64/getUrlEncoder)) (byte-array [-5 -1]))))
  (is (= "+/8=" (.encodeToString (Base64/getEncoder) (byte-array [-5 -1]))))
  (is (= [-5 -1] (vec (.decode (Base64/getUrlDecoder) "-_8"))))
  (is (thrown? IllegalArgumentException (.decode (Base64/getDecoder) "Zm9v!")))
  (is (thrown? IllegalArgumentException (.decode (Base64/getDecoder) "Z"))))
