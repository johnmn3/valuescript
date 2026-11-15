#!/usr/bin/env bash
# Go adapter conformance. Evidence lands in evidence/conformance-go.txt.
set -u
cd "$(dirname "$0")"
export PATH="$HOME/opt/go/bin:$PATH"
export GOPROXY=off GOFLAGS=-mod=mod CGO_ENABLED=0
mkdir -p evidence
OUT=evidence/conformance-go.txt
{
  echo "go adapter conformance — $(date -Is) — box: $(hostname) — $(go version)"
  go run ./cmd/conformance
  echo "conformance exit=$?"
  echo "--- testing.B (same anchor shape, ReportAllocs) ---"
  go test -run '^$' -bench BenchmarkKnownSlice -benchtime 3x . 2>&1 | grep -E "Benchmark|ok" 
} | tee "$OUT"
