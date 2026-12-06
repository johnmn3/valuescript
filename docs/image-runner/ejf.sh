#!/usr/bin/env bash
# the JVM arm's launcher: the tree's endive deps (src/hosts/jvm/deps.edn :run-endive), the spike ns from docs/image-runner;
# clojure -Sdeps without the tree alias's -XX:AOTCache jvm-opt (JDK 21 refuses it, §5)
cd /workspace/image-runner-spike/vs/src/hosts/jvm
exec timeout 900 clojure -Sdeps '{:aliases {:ej {:extra-paths ["/workspace/image-runner-spike/work/endive-fix" "/workspace/image-runner-spike/work/ej-src"] :extra-deps {run.endive/compiler {:local/root "endive-patch/compiler-1.2.0-vs-fncache.7.jar"} org.ow2.asm/asm {:mvn/version "9.11.1"} org.ow2.asm/asm-commons {:mvn/version "9.11.1"} org.ow2.asm/asm-util {:mvn/version "9.11.1"} run.endive/runtime {:mvn/version "1.2.0"} run.endive/wasm {:mvn/version "1.2.0"} run.endive/wasi {:mvn/version "1.2.0"} run.endive/log {:mvn/version "1.2.0"}} :jvm-opts ["-Xss64m" "-Xmx'"${EJ_XMX:-3g}"'"] :main-opts ["-m" "'"${EJ_MAIN:-vs.spike.endive-records}"'"]}}}' -M:ej "$@"
