(ns readme-cmds-test
  "R6 (docs/examples/ example projects): vs.toolchain.readme-cmds, the reader that turns a README's ```console blocks into the
   steps toolchain/check-examples.vs runs — so the README's commands are the test's commands, word for word."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.readme-cmds :as rc]))

(def env {"PWD" "/r" "PATH" "/usr/bin" "X" "x"})
(defn- look [k] (get env k))

(deftest tokenize-words
  (is (= ["vs" "run" "src/hello/core.vs" "Ada"] (:words (rc/tokenize "vs run src/hello/core.vs  Ada" look))))
  (testing "quotes group; single quotes do not expand"
    (is (= ["echo" "a b" "$X" "x y"] (:words (rc/tokenize "echo 'a b' '$X' \"$X y\"" look)))))
  (testing "$NAME and ${NAME} expand; an unknown name is empty; a lone $ stays"
    (is (= ["/r/bin:/usr/bin" "x-x" "" "$"] (:words (rc/tokenize "$PWD/bin:$PATH ${X}-$X $NOPE $" look)))))
  (testing "a # word starts the comment; a # inside a word does not"
    (is (= {:words ["vs" "a#b"] :comment "exit 1"} (rc/tokenize "vs a#b   # exit 1" look)))))

(deftest steps
  (is (= {:cd "docs/examples/hello"} (rc/step "cd docs/examples/hello" look)))
  (is (= {:export ["PATH" "/r/bin:/usr/bin"]} (rc/step "export PATH=$PWD/bin:$PATH" look)))
  (is (= {:argv ["vs" "run" "app/main.vs"] :env {"VS_CLJ_ROOTS" "src"} :exit 0}
         (rc/step "VS_CLJ_ROOTS=src vs run app/main.vs" look)))
  (is (= {:argv ["vs" "run" "x.vs" "a=b"] :env {} :exit 2} (rc/step "vs run x.vs a=b  # exit 2" look)))
  (testing "a comment that is not `exit N` expects 0"
    (is (= 0 (:exit (rc/step "vs run x.vs # builds it" look)))))
  (is (nil? (rc/step "   " look))))

(def readme
  "# hello\n\nText.\n\n```console\n$ cd docs/examples/hello\n$ vs run src/hello/core.vs\nHello, world!\n\n```\n\n```clojure\n$ not a step\n```\n\n```console\n$ vs run src/hello/core.vs Ada   # the name\nHello, Ada!\n```\n")

(deftest blocks-read
  (let [bs (rc/blocks readme)]
    (is (= 3 (count bs)))
    (is (= {:line 6 :cmd "cd docs/examples/hello" :out []} (nth bs 0)))
    (is (= {:line 7 :cmd "vs run src/hello/core.vs" :out ["Hello, world!"]} (nth bs 1)))
    (is (= ["Hello, Ada!"] (:out (nth bs 2))) "a non-console block is not read")))

(deftest out-matching
  (is (rc/out-matches? [] "anything"))
  (is (rc/out-matches? ["Hello, world!"] "Hello, world!\n"))
  (is (not (rc/out-matches? ["Hello, world!"] "Hello, Ada!\n")))
  (is (not (rc/out-matches? ["a"] "a\nb\n")) "extra output fails")
  (is (rc/out-matches? ["..." "done"] "x\ny\ndone\n"))
  (is (rc/out-matches? ["a" "..." "z"] "a\nz\n"))
  (is (not (rc/out-matches? ["a" "..." "z"] "a\nb\n"))))
