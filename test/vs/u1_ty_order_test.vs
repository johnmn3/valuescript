(ns u1-ty-order-test
  "Unit 1 (docs/type-system/U1-*.md §2.3, §2.6, §2.7): the session's definition order, vs.analyzer/ty-order, is a vector
   of names, each name once, in first-definition order. ty-dump-rows (a type F row per name) and ty-close-now! (the SCC
   re-solve) read it. MEASURED 2026-12-15 by unit 7 on 6d99523c3bd's dev image, in an eve-mint session with VS_TYPES=1:
   after `(defn u7-addk [x k] (+ x k))` it held `[\\u \\s \\e \\r \\/ \\u \\7 \\- \\a \\d \\d \\k …]`, every name's characters
   spliced in. The session dumped 0 type rows (no record carries a `type` line), the re-solve found 0 names, and ty-in?
   scanned every character on each put. ty-env and the predicate list were correct, so certificates were unaffected.
   The producer is THE LINK, not ty-put!, swap! or conj: ty-put!'s value-position `(swap! ty-order conj name)` is a
   direct call of the bare leaf `swap!` at 3 arguments, and the pair link bound it by tail to vs.core/swap!
   [atm f & args], whose one entry takes the packed rest as its third parameter, so the name went in unpacked and
   prog-h-state-swapn applied conj over its characters. A session program's link binds the same site to
   vs.core/prog--swap!--3 and is correct (a keyword name threw `Don't know how to create ISeq from`). Fixed in boot.vs:
   the pair link yields a bare leaf to the stream's exact-arity core def (THE PAIR LINK'S YIELD, $lk_pyield), as a
   program link does. These tests run ty-put!, which is pair-linked corpus code, so they read the pair's binding."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]))

(defn- with-empty-env [f]   ;; -> f's result; the session's ty-env and ty-order as they were before
  (let [env0 (deref an/ty-env) ord0 (deref an/ty-order)]
    (reset! an/ty-env {})
    (reset! an/ty-order [])
    (let [r (try (f) (catch Throwable e e))]
      (reset! an/ty-env env0)
      (reset! an/ty-order ord0)
      r)))

(deftest ty-put-keeps-each-name-once-as-one-entry
  (is (= ["t/a" "t/bc"]
         (with-empty-env (fn []
                           (an/ty-put! "t/a" {:text "x" :cs nil :src :session})
                           (an/ty-put! "t/bc" {:text "y" :cs nil :src :session})
                           (an/ty-put! "t/a" {:text "z" :cs nil :src :session})
                           (deref an/ty-order))))))

(deftest ty-put-passes-the-third-argument-of-its-swap-whole
  ;; the value-position 3-arg swap! in pair-linked corpus code: a name that is not a string goes in as one entry
  (is (= [:k [1 2] "t/a"]
         (with-empty-env (fn []
                           (an/ty-put! :k {:text "x" :cs nil :src :session})
                           (an/ty-put! [1 2] {:text "y" :cs nil :src :session})
                           (an/ty-put! "t/a" {:text "z" :cs nil :src :session})
                           (deref an/ty-order))))))

(deftest ty-put-keeps-the-latest-entry-for-a-repeated-name
  (is (= "z"
         (with-empty-env (fn []
                           (an/ty-put! "t/a" {:text "x" :cs nil :src :session})
                           (an/ty-put! "t/a" {:text "z" :cs nil :src :session})
                           (:text (get (deref an/ty-env) "t/a")))))))

(deftest the-dump-carries-a-type-row-per-session-name-sorted
  (is (= ["t/a z" "t/bc y"]
         (with-empty-env (fn []
                           (an/ty-put! "t/bc" {:text "y" :cs nil :src :session})
                           (an/ty-put! "t/a" {:text "x" :cs nil :src :session})
                           (an/ty-put! "t/a" {:text "z" :cs nil :src :session})
                           (an/ty-put! "t/d" {:text "w" :cs nil :src :installed})
                           (vec (take 2 (an/ty-dump-rows))))))))
