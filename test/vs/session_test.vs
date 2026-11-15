(ns session-test
  "vs.session — cookie parse/serialize and HMAC value signing, pinned
   against the JS original's answers: the sign-value vectors were
   cross-checked against node:crypto's createHmac (the primitive the
   retired JS vs.session called), and the serialize-cookie strings
   are its exact output shape."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.session :as session]))

(deftest parse-cookies-test
  (testing "shapes"
    (is (= {} (session/parse-cookies nil)))
    (is (= {} (session/parse-cookies "")))
    (is (= {"a" "1" "b" "2"} (session/parse-cookies "a=1; b=2")))
    (is (= {"a" "2"} (session/parse-cookies "a=1; a=2"))))
  (testing "splitting and decoding"
    (is (= {"a" "x=y"} (session/parse-cookies "a=x=y")))
    (is (= {"a" "hello world"} (session/parse-cookies "a=hello%20world")))
    (is (= {"a" "/p|q"} (session/parse-cookies "a=%2Fp%7Cq")))
    (is (= {"a" "%zz"} (session/parse-cookies "a=%zz")))
    (is (= {"b" "2"} (session/parse-cookies "novalue; b=2")))))

(deftest serialize-cookie-test
  (is (= "n=v; Path=/" (session/serialize-cookie "n" "v")))
  (is (= "sb_session=abc; Max-Age=600; Path=/; HttpOnly; SameSite=Lax"
         (session/serialize-cookie "sb_session" "abc"
           {:max-age 600 :same-site :lax :http-only true :path "/"})))
  (is (= "sb_session=; Max-Age=0; Path=/; HttpOnly"
         (session/serialize-cookie "sb_session" ""
           {:max-age 0 :path "/" :http-only true})))
  (is (= "n=a%20b%26c; Path=/" (session/serialize-cookie "n" "a b&c")))
  (is (= "n=v; Path=/x; Domain=ex.com; Secure; SameSite=Strict"
         (session/serialize-cookie "n" "v"
           {:path "/x" :domain "ex.com" :secure true :same-site "strict"}))))

(deftest sign-value-test
  (testing "known answers (node:crypto createHmac, base64url)"
    (is (= "/cb|1893456000|0123456789abcdef0123456789abcdef.KB8uVwpZHBL0Ga_BPN6s7YxDG8H-XYoELPbibgtT_2c"
           (session/sign-value "/cb|1893456000|0123456789abcdef0123456789abcdef" "shh")))
    (is (= "a.b.c.kQTytmMaSl-CRaOXircopksTO42iJvIfTn0JWWef9eM"
           (session/sign-value "a.b.c" "s3cret")))
    (is (= ".i7mQxAp9YcuXWXqUISUCW-UKyL63RDbjc1uYiTp_ZiA"
           (session/sign-value "" "k")))))

(deftest unsign-value-test
  (is (= "a.b.c" (session/unsign-value "a.b.c.kQTytmMaSl-CRaOXircopksTO42iJvIfTn0JWWef9eM" "s3cret")))
  (is (= "/cb|1893456000|0123456789abcdef0123456789abcdef"
         (session/unsign-value
           (session/sign-value "/cb|1893456000|0123456789abcdef0123456789abcdef" "shh") "shh")))
  (is (nil? (session/unsign-value "a.b.c.kQTytmMaSl-CRaOXircopksTO42iJvIfTn0JWWef9eM" "wrong-secret")))
  (is (nil? (session/unsign-value "a.b.c.kQTytmMaSl-CRaOXjrcopksTO42iJvIfTn0JWWef9eM" "s3cret")))
  (is (nil? (session/unsign-value "no-dot-here" "s3cret")))
  (is (nil? (session/unsign-value "trailingdot." "s3cret")))
  (is (nil? (session/unsign-value nil "s3cret"))))

(deftest cookie-round-trip-test
  (testing "a signed state value survives serialize -> parse byte-identically"
    (let [state (session/sign-value "/dash|1704067800|0123456789abcdef0123456789abcdef" "shh")
          header (session/serialize-cookie "sb_oauth_state" state {:max-age 600 :path "/"})]
      (is (= state (get (session/parse-cookies header) "sb_oauth_state"))))))
