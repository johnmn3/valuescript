(ns k6-lookingat-string-test
  "K6, three things instaparse and compojure need at a program's compile and run, each MEASURED before (2026-12-17):
   - Matcher.lookingAt matches at the subject's start in one anchored search (scratchpad rec44: it walked every match of
     the whole subject per ask; instaparse.abnf's parser built at load cost +6,272 pages and 254 s, and usermanager's
     `vs run` trapped out of memory at the dump);
   - String's charAt, subSequence and length read the string itself (rec45: 28.6 ms a .subSequence of 1,380 characters);
   - a top-level extend-protocol is loaded into the compile session, so a macro may call the method (rec41: compojure's
     Renderable answered \"No implementation of method: :render … java.lang.String\" at compile time)."
  (:require [clojure.test :refer [deftest is]]))

(deftest looking-at-anchors-at-the-start
  (let [m (re-matcher #"b+" "bbba")]
    (is (true? (.lookingAt m)))
    (is (= "bbb" (.group m))))
  (is (false? (.lookingAt (re-matcher #"b+" "abbb"))))
  (let [m (re-matcher #"(a)(x)?" "ab")]
    (is (true? (.lookingAt m)))
    (is (= "a" (.group m 1)))
    (is (nil? (.group m 2))))
  (let [m (re-matcher #"(?x) a+ # letters" "aaz")]
    (is (true? (.lookingAt m)))
    (is (= "aa" (.group m)))))

(deftest string-members-read-utf16-units
  (is (= "él" (.subSequence "héllo" 1 3)))
  (is (= "llo" (.substring "héllo" 2)))
  (is (= \é (.charAt "héllo" 1)))
  (is (= 3 (.length "a😀")))
  (is (thrown? Exception (.substring "abc" 2 5))))

(defprotocol K6Render (k6-render [x]))
(extend-protocol K6Render
  String (k6-render [s] (str "s:" s)))
(defmacro k6-render-at-compile [] (k6-render "a"))

(deftest extend-protocol-is-loaded-for-macros
  (is (= "s:a" (k6-render-at-compile))))
