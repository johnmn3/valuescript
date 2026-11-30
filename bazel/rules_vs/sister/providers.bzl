"""SisterRuntimeInfo — a prebuilt sister runtime fetched by digest from the §3.3 CAS layout (IMPL-PLAN §3.5)."""

SisterRuntimeInfo = provider(
    doc = "One sister_runtime target: the runtime blob, its digest and its {:version :platform} configuration.",
    fields = {
        "sister": "string: the sister keyword's name (glojure, jank, wasi_sdk, …) — W3-D's :sister",
        "version": "string: the runtime version (glojure 0.7.22, …)",
        "platform": "string: the runtime platform (linux-amd64, wasm32-wasip1, …)",
        "digest": "string: sha256 of the blob as fetched — the fetch failed unless the bytes hashed to it",
        "entry": "File: the runtime's entry point (glj binary, clang++ driver, …)",
        "files": "depset of File: everything the runtime ships (sysroot, libs)",
    },
)
