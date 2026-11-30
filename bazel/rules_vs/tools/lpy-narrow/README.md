# lpy-narrow — in-module stubs for ungranted preview1 imports

Deterministic tool that rewrites a `wasi_snapshot_preview1` python.wasm so
`environ_*`, `args_*`, and the other ungranted extras are no longer imports.
They become internally defined functions. The 5-name `:lpy` spawn grant is
not widened (`cli/environment` is not added).

```
python3 narrow_python_wasm.py IN.wasm OUT.wasm
```

`args_impl.wat` / `args_impl.wasm` (wat2wasm 1.0.39) provide the environ/args
bodies. In-module defaults (used when no preopen file is present):
`PYTHONHASHSEED=0`, `SOURCE_DATE_EPOCH=0`, `PYTHONDONTWRITEBYTECODE=1`, and
argv0 `cross-build/wasm32-wasip1/python.wasm`. `lpy_action.sh` supplies the
real compile argv/environ as NUL-separated `__lpy_argv` and `__lpy_environ`
in a preopen (granted filesystem), not via `cli/environment`.

Empty environ (zero vars, no defaults) causes CPython to call `random_get`
from `_Py_HashRandomization_Init`. Empty argv (no argv0) leaves the stdlib
unresolved (`ModuleNotFoundError: encodings`). Those call chains were
measured; the defaults stay in-module and the grant is not widened.

The full-reach rehearsal ceiling (`739110bc…`, 14 interfaces) stays on file.
The narrowed blob is not committed; pin its sha256 in
`docs/bazel-lanes/w4-basilisp/wasm-cpython-pin.edn` (`:narrowed`).
