#!/usr/bin/env bash
# W7-JAR-CAPS-1 — run the caps.edn assertion and print miniature jar digests.
# Staged from the pushed WIP SHA. Work from the tree root. No Bazel.
set -euo pipefail
export VS_ENGINE=wasmtime
export VS_TEST_LEGS=0
echo "VENUE-START $(date '+%F %T %Z') host=$(hostname) load=$(cat /proc/loadavg)"
echo "HEAD $(git rev-parse HEAD) branch=$(git branch --show-current || true)"
s=$(date +%s)
bin/vs test -v build_jar_test
echo "TEST-EXIT $? elapsed $(( $(date +%s)-s ))s"
s=$(date +%s)
bin/vs run toolchain/print-jar-digests.vs
echo "DIGEST-EXIT $? elapsed $(( $(date +%s)-s ))s"
echo "VENUE-END $(date '+%F %T %Z') load=$(cat /proc/loadavg)"
