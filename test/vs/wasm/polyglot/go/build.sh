#!/bin/bash
# The Go fixture: shapes.wit's api in Go, built by tinygo 0.39.0 (Go 1.24.7, LLVM 19.1.2) for wasm-unknown — no
# imports. The bindings are wit-bindgen-cli 0.63.0's (`wit-bindgen go`); they target the Go toolchain's wasip2 through
# go.bytecodealliance.org/pkg v0.4.0 (which declares go 1.27.1), so three deterministic steps fit them to tinygo:
#   1. the package is vendored as witpkg/ with its go directive lowered to 1.24, its async/futures/streams dropped
#      (unused by shapes.wit) and wit/runtime/runtime.go replaced by runtime_tinygo.go (that file's header says why);
#   2. gen/go.mod's go directive lowered to 1.24 and the package replaced by ../witpkg;
#   3. gen/wit_exports.go's two `runtime.Pinner{}` read `witRuntime.Pinner{}` and its "runtime" import is dropped.
# The implementation is gen/export_vs_shapes_api/api.go (ours; wit-bindgen leaves it alone).
set -euo pipefail
cd "$(dirname "$0")"
wit-bindgen go ../shapes.wit --world shapes --out-dir gen
D="$(go env GOMODCACHE)/go.bytecodealliance.org/pkg@v0.4.0"
[ -d "$D" ] || (cd gen && GOTOOLCHAIN=auto go mod download go.bytecodealliance.org/pkg@v0.4.0)
rm -rf witpkg && mkdir -p witpkg/wit && cp -r "$D/wit/types" "$D/wit/runtime" witpkg/wit/ && cp "$D/go.mod" "$D/LICENSE" witpkg/
chmod -R u+w witpkg
rm -f witpkg/wit/types/future.go witpkg/wit/types/stream.go
cp runtime_tinygo.go witpkg/wit/runtime/runtime.go
sed -i 's/^go 1\.27\.1$/go 1.24/' witpkg/go.mod
sed -i 's/^go 1\.25$/go 1.24/' gen/go.mod
grep -q '^replace go.bytecodealliance.org/pkg' gen/go.mod || printf '\nreplace go.bytecodealliance.org/pkg => ../witpkg\n' >> gen/go.mod
sed -i 's/= runtime\.Pinner{}/= witRuntime.Pinner{}/; /^\t"runtime"$/d' gen/wit_exports.go
(cd gen && GOTOOLCHAIN=local tinygo build -target=wasm-unknown -o ../shapes-go.wasm .)
echo "built shapes-go.wasm ($(wc -c < shapes-go.wasm) bytes)"
