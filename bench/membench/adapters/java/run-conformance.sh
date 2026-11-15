#!/usr/bin/env bash
# Java adapter conformance: JMH (-prof gc) vs JFR (ObjectAllocationSample)
# on the SAME analytic op, plus an Epsilon availability check.
# Measured runtime is the JDK 21 JRE; sources are compiled with the JDK 25
# javac at --release 21 because this box's JDK 21 is a JRE (no compiler).
# All JVMs capped at -Xmx512m. Evidence: evidence/conformance-java.txt.
set -u
cd "$(dirname "$0")"
JAVA21="$HOME/opt/jdk-21.0.7+6-jre/bin/java"
JAVAC25="$HOME/opt/jdk-25.0.5+8/bin/javac"
mkdir -p build evidence
OUT=evidence/conformance-java.txt
CP="build/classes:lib/jmh-core-1.37.jar:lib/jmh-generator-annprocess-1.37.jar:lib/jopt-simple-5.0.4.jar:lib/commons-math3-3.6.1.jar"
{
  echo "java adapter conformance — $(date -Is) — box: $(hostname)"
  "$JAVA21" -version 2>&1 | head -1
  echo "compiler: $("$HOME/opt/jdk-25.0.5+8/bin/javac" -version 2>&1) (--release 21)"
  # NOTE: -processorpath is required explicitly — with this javac the JMH
  # processor is silently not discovered from -cp alone and the run dies
  # with "Unable to find the resource: /META-INF/BenchmarkList".
  "$JAVAC25" --release 21 -cp "lib/*" \
    -processorpath "lib/jmh-generator-annprocess-1.37.jar:lib/jmh-core-1.37.jar" \
    -d build/classes $(find src -name '*.java') \
    && echo "compiled"
  echo "--- JMH -prof gc (in-process, -f 0: the sandbox proxy hijacks the hostname-loopback the fork link needs) ---"
  "$JAVA21" -Xmx512m -cp "$CP" membench.JmhKnownAlloc -prof gc -f 0 -rf text -rff build/jmh-result.txt > build/jmh-run.txt 2>&1
  grep -E "allocOp|gc\.alloc" build/jmh-result.txt | head -8
  echo "--- JFR standalone (300 ops, in-process windowed recording) ---"
  "$JAVA21" -Xmx512m -cp build/classes membench.JfrKnownAlloc 300 build/rec.jfr | tee build/jfr-run.txt
  "$JAVA21" -cp build/classes membench.JfrSum build/rec.jfr | tee build/jfr-sum.txt
  echo "--- Epsilon availability (same workload, no collection) ---"
  "$JAVA21" -Xmx512m -XX:+UnlockExperimentalVMOptions -XX:+UseEpsilonGC \
    -cp build/classes membench.JfrKnownAlloc 300 | tee build/epsilon-run.txt
  echo "--- cross-check ---"
  python3 crosscheck.py build/jmh-result.txt build/jfr-run.txt build/jfr-sum.txt build/epsilon-run.txt
  echo "crosscheck exit=$?"
} | tee "$OUT"
