(ns url-test
  "L18 M6 — vs.http.url: percent-decoding, query strings and absolute URLs in .vs. The expected values of the `parse`
   rows are what Node's `new URL(s)` answers for the same text (host, hostname, port, pathname, search, hash)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.http.url :as u]))

(deftest decode-escapes
  (is (= "abc" (u/decode "abc")))
  (is (= "a b/c:d" (u/decode "a%20b%2Fc%3Ad")))
  (is (= "https://broker.example/health?x=1" (u/decode "https%3A%2F%2Fbroker.example%2Fhealth%3Fx%3D1")))
  (testing "hex digits in either case"
    (is (= "/" (u/decode "%2f")))
    (is (= "/" (u/decode "%2F"))))
  (testing "+ is a plus in a component (a space only in a query: query-pairs)"
    (is (= "a+b" (u/decode "a+b"))))
  (testing "UTF-8 escapes decode to the character"
    (is (= "é" (u/decode "%C3%A9")))
    (is (= "€" (u/decode "%E2%82%AC")))
    (is (= "a€b" (u/decode "a%E2%82%ACb"))))
  (testing "a malformed escape is left as written"
    (is (= "100%" (u/decode "100%")))
    (is (= "%zz" (u/decode "%zz")))
    (is (= "%4" (u/decode "%4")))
    (is (= "%C3" (u/decode "%C3")))
    (is (= "%C3x" (u/decode "%C3x")))
    (is (= "%80" (u/decode "%80")))
    (is (= "%C0%AF" (u/decode "%C0%AF"))))
  (testing "text after a malformed escape still decodes"
    (is (= "%zz /" (u/decode "%zz%20%2F")))))

(deftest query-reading
  (is (= [] (u/query-pairs nil)))
  (is (= [] (u/query-pairs "")))
  (is (= [["n" "5"]] (u/query-pairs "n=5")))
  (is (= [["a" "1"] ["b" "2"] ["a" "3"]] (u/query-pairs "a=1&b=2&a=3")))
  (testing "a name with no = has the empty value; empty parts are skipped"
    (is (= [["flag" ""] ["x" "1"]] (u/query-pairs "flag&&x=1")))
    (is (= [["k" ""]] (u/query-pairs "k="))))
  (testing "+ is a space and escapes decode, in names and values; only the first = splits"
    (is (= [["a b" "c d"]] (u/query-pairs "a+b=c%20d")))
    (is (= [["t" "https://broker.example/x?y=1"]] (u/query-pairs "t=https%3A%2F%2Fbroker.example%2Fx%3Fy%3D1")))
    (is (= [["t" "a=b"]] (u/query-pairs "t=a=b"))))
  (testing "query-get is the first value, nil when absent"
    (is (= "1" (u/query-get "a=1&a=2" "a")))
    (is (nil? (u/query-get "a=1" "b")))
    (is (nil? (u/query-get nil "a")))
    (is (= "" (u/query-get "a=" "a")))))

(defn- bits [s]
  (let [p (u/parse s)]
    (when p (mapv p [:host :hostname :port :pathname :search :hash]))))

(deftest parse-absolute-urls
  (testing "the allowlist's own shapes"
    (is (= ["inf01.broker.example" "inf01.broker.example" "" "/health" "" ""]
           (bits "https://inf01.broker.example/health")))
    (is (= ["store.example" "store.example" "" "/" "" ""] (bits "https://store.example")))
    (is (= ["store.example" "store.example" "" "/a/b" "?x=1&y=2" "#f"] (bits "https://store.example/a/b?x=1&y=2#f"))))
  (testing "the host is lower case; the scheme's default port is dropped, another port kept"
    (is (= ["broker.example" "broker.example" "" "/" "" ""] (bits "HTTPS://Broker.Example:443/")))
    (is (= ["broker.example:8443" "broker.example" "8443" "/" "" ""] (bits "https://broker.example:8443/")))
    (is (= ["a.b" "a.b" "" "/" "" ""] (bits "http://a.b:80")))
    (is (= ["a.b:443" "a.b" "443" "/" "" ""] (bits "http://a.b:443"))))
  (testing "userinfo is not part of the host: a credential prefix cannot spoof an allowlisted name"
    (is (= ["evil.example" "evil.example" "" "/" "" ""] (bits "https://broker.example@evil.example/")))
    (is (= ["broker.example" "broker.example" "" "/" "" ""] (bits "https://user:pw@broker.example/"))))
  (testing "a backslash is a slash for a special scheme; extra slashes are skipped"
    (is (= ["a.b" "a.b" "" "/x" "" ""] (bits "https:\\\\a.b\\x")))
    (is (= ["a.b" "a.b" "" "/" "" ""] (bits "https:///a.b/"))))
  (testing "the authority ends at the first / ? or #"
    (is (= ["a.b" "a.b" "" "/" "?q" ""] (bits "https://a.b?q")))
    (is (= ["a.b" "a.b" "" "/" "" "#h"] (bits "https://a.b#h")))
    (is (= ["a.b" "a.b" "" "/p" "" "#h?not-a-query"] (bits "https://a.b/p#h?not-a-query"))))
  (testing "an empty ? or # is no search or hash"
    (is (= ["a.b" "a.b" "" "/" "" ""] (bits "https://a.b/?#"))))
  (testing "surrounding whitespace is trimmed"
    (is (= ["a.b" "a.b" "" "/" "" ""] (bits "  https://a.b/ ")))))

(deftest parse-non-urls
  (testing "no scheme, an empty host of a special scheme, a bad port: not a URL"
    (is (nil? (u/parse "not a url")))
    (is (nil? (u/parse "")))
    (is (nil? (u/parse "/health")))
    (is (nil? (u/parse "broker.example/health")))
    (is (nil? (u/parse "https://")))
    (is (nil? (u/parse "https:///")))
    (is (nil? (u/parse "https://a.b:xx/")))
    (is (nil? (u/parse "https://a.b:99999/"))))
  (testing "another scheme is a URL with an empty host unless it has //"
    (is (= ["" "" "" "text/plain,hi" "" ""] (bits "data:text/plain,hi")))
    (is (= ["a.b" "a.b" "" "/x" "" ""] (bits "foo://a.b/x")))
    (is (= ["" "" "" "" "" ""] (bits "mailto:")))))
