#!/bin/bash
# Lane U9 miniature: eve.mem/i32-pattern-bytes reflection + byte-identity (JVM seat, <=10 s)
CP="${CP:?set CP to clojure 1.12 + spec jars + eve src/adapter roots (see README)}"
timeout 10 ~/jdk/bin/java -cp "$CP" clojure.main -e "(set! *warn-on-reflection* true) (require 'eve.mem) (let [f @(resolve (quote eve.mem/i32-pattern-bytes))] (doseq [v [0 1 -1 -2 255 256 0x12345678 0x7FFFFFFF -2147483648 0xDEADBEEF 4294967295]] (println v (vec (f 2 v)))) (println :zero (vec (f 0 7))))" 2>&1 | grep -v '^true$\|recur arg\|Auto-boxing'
