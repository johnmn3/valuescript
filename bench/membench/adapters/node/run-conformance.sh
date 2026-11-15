#!/usr/bin/env bash
# Node adapter conformance. Evidence lands in evidence/conformance-node.txt.
set -u
cd "$(dirname "$0")"
mkdir -p evidence
OUT=evidence/conformance-node.txt
{
  echo "node adapter conformance — $(date -Is) — box: $(hostname) — node $(node --version)"
  node --expose-gc conformance.js
  echo "exit=$?"
} | tee "$OUT"
