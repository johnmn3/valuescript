#!/usr/bin/env bash
# Rust adapter conformance. Evidence lands in evidence/conformance-rust.txt.
# Offline build: the crate has zero dependencies.
set -u
cd "$(dirname "$0")"
mkdir -p evidence
export PATH="$HOME/.cargo/bin:$PATH"
export CARGO_NET_OFFLINE=true
{
  echo "rust adapter conformance — $(date -Is) — box: $(hostname) — $(rustc --version)"
  cargo build --release 2>&1 | tail -2
  ./target/release/conformance
  echo "exit=$?"
} | tee evidence/conformance-rust.txt
