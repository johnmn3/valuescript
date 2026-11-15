#!/bin/bash
# The Rust fixture: shapes.wit's api through wit-bindgen's macro (crate wit-bindgen 0.47), cargo 1.97 for
# wasm32-unknown-unknown (no imports; a table and an element segment), copied to shapes-rust.wasm.
set -euo pipefail
cd "$(dirname "$0")"
cargo build --release --target wasm32-unknown-unknown
cp target/wasm32-unknown-unknown/release/shapes_rust.wasm shapes-rust.wasm
echo "built shapes-rust.wasm ($(wc -c < shapes-rust.wasm) bytes)"
