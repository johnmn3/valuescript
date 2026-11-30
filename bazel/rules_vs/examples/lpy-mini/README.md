# lpy-mini

Venue workspace for W4-B `basilisp_library`. A box rehearsal of `bazel build //:mini_paths` was run after the label-defect receipt; venue receipt is still required.

```
export LPY_PREFIX=...   # CPython WASI prefix (Lib/ + python.wasm)
export LPY_WASM_DIGEST=$(sha256sum $LPY_PREFIX/cross-build/wasm32-wasip1/python.wasm | awk '{print $1}')
cd bazel/rules_vs/examples/lpy-mini
bazel build //:mini_paths //:mini_lib
```

The canonical `LPY_WASM_DIGEST` is the W3-D-2 venue digest
`9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7`.

On the box, the compile payload is `bazel/rules_vs/tools/lpy_compile.py`
(inside python.wasm). The determinism gate and Layer-2 comparison are VS:

```
VS_ENGINE=wasmtime bin/vs run toolchain/check-lpy-determinism.vs --proof docs/bazel-lanes/w4-basilisp/determinism-proof.edn
VS_ENGINE=wasmtime bin/vs run toolchain/lpy-prove.vs --mini \
  --baseline docs/bazel-lanes/w4-basilisp/evidence/wasi-trace/baseline.log \
  --unit docs/bazel-lanes/w4-basilisp/evidence/wasi-trace/unit.log
```

See `docs/bazel-lanes/w4-basilisp/venue-bazel.sh` and the JOB REQUEST.
