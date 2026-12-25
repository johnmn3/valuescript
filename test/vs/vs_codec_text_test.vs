(ns vs-codec-text-test
  "vs.codec's text codecs (atom.broker G4, 2026-12-08: the broker's JWTs, password hashes and OAuth URLs called these
   names and nothing defined them). base64url against RFC 4648 §10's vectors (unpadded, §5's alphabet), the alphabet's
   two characters on bytes that need them (Python's base64.urlsafe_b64encode); percent-encoding against Python's
   urllib.parse.quote(safe=\"-._~\")."
  (:require [clojure.test :refer [deftest is]]
            [vs.codec :as codec]))

(deftest rfc4648-base64url
  (is (= ["" "Zg" "Zm8" "Zm9v" "Zm9vYg" "Zm9vYmE" "Zm9vYmFy"]
         (mapv codec/base64url-encode ["" "f" "fo" "foo" "foob" "fooba" "foobar"])) "§10, unpadded")
  (is (= "-_8" (codec/base64url-encode-bytes [0xfb 0xff])) "- and _ in place of + and /")
  (is (= "--__" (codec/base64url-encode-bytes [0xfb 0xef 0xff])))
  (is (= ["" "f" "fo" "foo" "foob" "fooba" "foobar"]
         (mapv codec/base64url-decode ["" "Zg" "Zm8" "Zm9v" "Zm9vYg" "Zm9vYmE" "Zm9vYmFy"])))
  (is (= "foob" (codec/base64url-decode "Zm9vYg==")) "padded as well")
  (is (= [0xfb 0xef 0xff] (codec/base64url-decode-bytes "--__")))
  (is (= [0xfb 0xff] (codec/base64url-decode-bytes "+/8=")) "the standard alphabet as well")
  (is (= (vec (range 256)) (codec/base64url-decode-bytes (codec/base64url-encode-bytes (vec (range 256)))))
      "every byte round-trips"))

(deftest base64url-decode-malformed
  ;; a token off the network can hold anything: what is no base64 character is skipped, never a throw (between U4 and
  ;; 2026-12-24 base64url-decode threw a NullPointerException on these)
  (is (= "foobar" (codec/base64url-decode "Zm9v*YmFy")))
  (is (= "foobar" (codec/base64url-decode "Zm9v\nYmFy")))
  (is (= [102 111 111 98 97 114] (codec/base64url-decode-bytes " Zm9v YmFy ")))
  (is (= ["" "" "" ""] (mapv codec/base64url-decode ["%%%" "Z" "=" nil])))
  (is (= [[] [] []] (mapv codec/base64url-decode-bytes ["%%%" "Z" nil]))))

(deftest hex-encode
  (is (= "00ff10ab" (codec/hex-encode [0 255 16 171])))
  (is (= "666f6f" (codec/hex-encode "foo")))
  (is (= "00ff10ab" (codec/hex-encode (binary 0 255 16 171))) "a binary (U4)")
  (is (= "_w" (codec/base64url-encode (binary 0xff))) "a binary (U4)"))

(deftest url-encode
  (is (= "a%20b%26c%2F%C3%A9-._~%21%27%28%29%2A" (codec/url-encode "a b&c/é-._~!'()*")))
  (is (= "https%3A%2F%2Fdev.atom.broker%2Fv1%2Fauth%2Fcallback%2Fgoogle"
         (codec/url-encode "https://dev.atom.broker/v1/auth/callback/google"))))
