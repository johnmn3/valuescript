# lpy-mini

Venue workspace for W4-B `basilisp_library`. Bazel is not run on the box.

```
export LPY_PREFIX=...   # CPython WASI prefix (Lib/ + python.wasm)
export LPY_WASM_DIGEST=$(sha256sum $LPY_PREFIX/cross-build/wasm32-wasip1/python.wasm | awk '{print $1}')
cd bazel/rules_vs/examples/lpy-mini
bazel build //:mini_paths //:mini_lib
```

See `docs/bazel-lanes/w4-basilisp/venue-bazel.sh` and the JOB REQUEST.
