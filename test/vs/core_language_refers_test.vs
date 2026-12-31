;; vs-test-core: vs
(ns core-language-refers-test
  "What THE DEFAULT CORE refers into a source from a language namespace (vs.main.compose core-language-refers): only a
   name the text holds, and pmap only where it stands as a value."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [vs.main.compose :as c]))

(def ctx (c/context "" "/" {}))
;; a path of its own for each text: a file's own names are kept by its path (THE SURFACE KEPT)
(def n (atom 0))
(defn text [body] (c/core-surface-text ctx (str "/test/vs/no_such_file_" (swap! n inc) ".vs") (str "(ns a.b)\n" body)))
(defn refers? [body nm] (str/includes? (text body) (str "[cohost.core-rest :refer [" nm "]]")))

(deftest a-name-the-text-holds
  (is (refers? "(def x (iteration f))" "iteration"))
  (is (not (str/includes? (text "(def x (iterate f 1))") "cohost.core-rest")))
  (is (not (refers? "(defn iteration [] 1)" "iteration")))
  (is (let [t (text "(def x [(iteration f) (partial pmap f)])")]
        (and (str/includes? t "[cohost.core-rest :refer [iteration]]") (str/includes? t "[cohost.core-rest :refer [pmap]]")))))

(deftest pmap-as-a-value-only
  (is (refers? "(def x (partial pmap f))" "pmap"))
  (is (refers? "(apply pmap [f c])" "pmap"))
  (is (refers? "(def g pmap)" "pmap"))
  (is (not (refers? "(pmap f c)" "pmap")))
  (is (not (refers? "(my-pmap f c) (x/pmap f)" "pmap"))))
