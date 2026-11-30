"""Repository rule: bind a local wasm CPython prefix (LPY_PREFIX) as @lpy_runtime.

The binary is not in git. The venue (or a box rehearsal) sets LPY_PREFIX to a
tree that contains cross-build/wasm32-wasip1/python.wasm and Lib/. This rule
symlinks that tree in and exposes a sister_runtime target whose digest is
checked at analysis/execution time.

Do not run Bazel on the box.
"""

def _lpy_runtime_repo_impl(rctx):
    prefix = rctx.os.environ.get("LPY_PREFIX", "") or rctx.attr.prefix
    digest = rctx.os.environ.get("LPY_WASM_DIGEST", "") or rctx.attr.digest
    if not prefix:
        fail("LPY_PREFIX is unset and no path was given. Point it at the CPython WASI prefix (Lib/ + cross-build/wasm32-wasip1/python.wasm).")
    if not digest:
        fail("LPY_WASM_DIGEST (or the digest attr) is required — sha256 of python.wasm. Measure it on this machine before the build.")
    wasm = prefix + "/cross-build/wasm32-wasip1/python.wasm"
    rctx.symlink(wasm, "python.wasm")
    rctx.symlink(prefix, "prefix")
    rctx.file("WORKSPACE", "")
    rctx.file(
        "BUILD.bazel",
        """load("@rules_vs//vs:sister_runtime.bzl", "sister_runtime")

exports_files(["python.wasm"])

filegroup(
    name = "prefix",
    srcs = glob(["prefix/**"], exclude = ["prefix/**/*.*~"]),
    visibility = ["//visibility:public"],
)

sister_runtime(
    name = "wasm_cpython",
    sister = "wasm_cpython",
    version = "3.13.18",
    platform = "wasm32-wasip1",
    digest = "%s",
    artifact = "python.wasm",
    prefix = [":prefix"],
    visibility = ["//visibility:public"],
)
""" % digest,
    )

lpy_runtime_repo = repository_rule(
    implementation = _lpy_runtime_repo_impl,
    environ = ["LPY_PREFIX", "LPY_WASM_DIGEST"],
    local = True,
    attrs = {
        "prefix": attr.string(doc = "fallback prefix if LPY_PREFIX is unset"),
        "digest": attr.string(doc = "fallback sha256 if LPY_WASM_DIGEST is unset"),
    },
    doc = "Bind a local wasm CPython prefix as @lpy_runtime.",
)

def _lpy_ext_impl(mctx):
    prefix = ""
    digest = ""
    for mod in mctx.modules:
        for tag in mod.tags.runtime:
            if tag.prefix:
                prefix = tag.prefix
            if tag.digest:
                digest = tag.digest
    lpy_runtime_repo(name = "lpy_runtime", prefix = prefix, digest = digest)

_runtime_tag = tag_class(attrs = {
    "prefix": attr.string(),
    "digest": attr.string(),
})

lpy = module_extension(
    implementation = _lpy_ext_impl,
    tag_classes = {"runtime": _runtime_tag},
    doc = "Expose @lpy_runtime from LPY_PREFIX / LPY_WASM_DIGEST.",
)
