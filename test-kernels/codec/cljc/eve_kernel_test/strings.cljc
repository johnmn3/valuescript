;; GENERATED from vs/test/eve-kernel/strings.cases by vs/test/eve-kernel/gen-probes — do not edit: edit the cases.
(ns eve-kernel-test.strings
    "KE-1's strings cases — test code, not eve's (the string arities eve's resident code calls (KE-0 §10.1.4): str past three args, subs, char, clojure.string/replace, str and pr-str of collections): each case of vs/test/eve-kernel/strings.cases a thunk here, so
   that the same thunk runs on the JVM and, compiled into the codec test kernel by toolchain/eve-kernel (`--set codec`),
   inside it — where eve.net.codec/encode images what it answers. (run i) is case i's value."
    (:require [clojure.string]))

(def cases
  ;; Case rows are test data: a coercion applied to a value already of the target type
  ;; ((double 2.5), (boolean false), (char \z), (unchecked-int \b)) is a case the kernel must answer,
  ;; not redundant code — the per-form kondo ignores below carry that reason.
     [(fn [] [(str "a" 1 :k \c) (str 1 2 3 4 5 6) (str nil "x" nil "y" 1.5 true) (str "a" "b" "c" "d" "e" "f" "g")])
      (fn [] [(subs "hello" 1) (subs "hello" 1 3) (subs "héllo" 2) (subs "abc" 3) (subs "abc" 0 0) (subs "日本語" 1 2)])
      (fn [] [(subs "a😀b" 1 3) (subs "a😀b" 3)])
      (fn [] [(char 97) (char 233) #_{:clj-kondo/ignore [:redundant-primitive-coercion]} (char \z) (char 26085)])
      (fn [] [(clojure.string/replace "hello world" "o" "0") (clojure.string/replace "aaa" "a" "bb") (clojure.string/replace "abc" \b \x) (clojure.string/replace "abc" "" "-") (clojure.string/replace "日本日" "日" "x")])
      (fn [] [(str [1 "a" :k]) (str {:a 1}) (str #{}) (str (list 1 2)) (pr-str [nil "q\"" \c 1.5])])
      (fn [] [\é \日 (str \é "x" \日) (int \é) (= \é (char 233)) (pr-str \é)])])

(defn run [i] ((nth cases i)))
