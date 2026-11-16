#!/bin/bash
# Lane U10 miniature (<=10 s): javac the shadow DynamicClassLoader, run mini.clj.
M=$HOME/.m2/repository/org/clojure; J=$M/clojure/1.12.0/clojure-1.12.0.jar
cd "$(dirname "$0")"
mkdir -p shadow && javac -nowarn -d shadow -cp $J src/clojure/lang/DynamicClassLoader.java 2>/dev/null
java -cp shadow:$J:$M/spec.alpha/0.5.238/spec.alpha-0.5.238.jar:$M/core.specs.alpha/0.4.74/core.specs.alpha-0.4.74.jar clojure.main mini.clj
