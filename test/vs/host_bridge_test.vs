(ns host-bridge-test
  "L18 C1 — vs.host: one bridge protocol every host serves, and a loud failure where no host serves it
   (the L18 plan C1). VSv1 contract: the Node host answered a program's fetch
   (1b37d45e:src/vs/stdlib/fetch.js); a call with nothing behind it must not answer silently. Under `vs test`
   (the stock wasmtime CLI) no VS_HOST is set, so every family is unserved."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.host :as host]))

(deftest no-host
  (testing "a request to an unserved family throws, naming the family"
    (is (thrown-with-msg? Exception #"no host serves op family :fetch" (host/fetch "http://x/")))
    (is (thrown-with-msg? Exception #"no host serves op family :kv" (host/kv-get "k")))
    (is (thrown-with-msg? Exception #"no host serves op family :net" (host/net-listen 0)))
    (is (thrown-with-msg? Exception #"no host serves op family :timer" (host/timer-wait 1)))
    (is (thrown-with-msg? Exception #"no host serves op family :http" (host/next-request))))
  (testing "with no host nothing is announced"
    (is (nil? (host/host-name)))
    (is (= #{} (host/served)))
    (is (false? (host/serves? :fetch)))))

(deftest frame-shape
  (testing "op! writes the exact frame: ESC _ vshost SP [null,family,verb,arg…] ESC backslash"
    (is (= (str "\u001b_vshost " "[null,\"net\",\"close\",3]" "\u001b\\")
           (with-out-str (host/op! [:net :close 3])))))
  (testing "a request's frame carries its rid first"
    (is (= (str "\u001b_vshost " "[7,\"kv\",\"get\",\"k\"]" "\u001b\\") (host/frame 7 [:kv :get "k"])))))

(deftest frame-long-strings
         (testing
           "a long string argument is written as the codec writes it: in quotes when it needs no escape, escaped when it does"
           (let [b64 (apply str (repeat 100 "QUJDRA=="))
                 esc (str (apply str (repeat 40 "ab\"cd")) "\n" (char 1))]
             (is (= (str "\u001b_vshost [3,\"fetch\",\"get\",\"" b64 "\",\""
                         (apply str (repeat 40 "ab\\\"cd"))
                         "\\n\\u0001\",null,\"b64\"]" "\u001b\\")
                    (host/frame 3 [:fetch :get b64 esc nil "b64"]))))))
