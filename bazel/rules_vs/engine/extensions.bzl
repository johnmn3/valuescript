"""The native engine's pinned downloads (//engine), a module extension so MODULE.bazel keeps only the sister pins.

engine = use_extension("//engine:extensions.bzl", "engine")
use_repo(engine, "endive_wasm_jar", "wasmtime_c_api_darwin_arm64", "wasmtime_c_api_linux_x86_64", "wasmtime_c_api_windows_x86_64")
"""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_archive", "http_jar")

# vs-embed's prebuilt wasmtime 45.0.1 c-api, one per target platform. linux: term/hosts/c/build's pin (measured
# 2026-10-30); darwin arm64 and windows x86_64 (mingw): sha256 of the release assets, measured on the box 2026-11-30
# 7:30 and 7:40 PM ET.
_WASMTIME_C_API_BUILD = """
load("@rules_cc//cc:defs.bzl", "cc_library")
cc_library(
    name = "wasmtime",
    srcs = ["lib/libwasmtime.a"],
    hdrs = glob(["include/**"]),
    includes = ["include"],
    visibility = ["//visibility:public"],
)
"""

_WASMTIME = "https://github.com/bytecodealliance/wasmtime/releases/download/v45.0.1/wasmtime-v45.0.1-"

def _engine_impl(_mctx):
    # The module compiler's pinned Endive jar (spike/chicory-selfhost/pins.sha256; vs-aot --jar's mirrors).
    http_jar(
        name = "endive_wasm_jar",
        sha256 = "3ec07534781714da4ae1e3703b04c552a3f943a31de15fcb58222929a800bfe6",
        urls = [
            "https://maven-central.storage-download.googleapis.com/maven2/run/endive/wasm/1.2.0/wasm-1.2.0.jar",
            "https://repo1.maven.org/maven2/run/endive/wasm/1.2.0/wasm-1.2.0.jar",
        ],
    )
    http_archive(
        name = "wasmtime_c_api_linux_x86_64",
        build_file_content = _WASMTIME_C_API_BUILD,
        sha256 = "641417c7b86324e3dd986cebd33da68e88963f2b7707a86551c366f178086d79",
        strip_prefix = "wasmtime-v45.0.1-x86_64-linux-c-api",
        urls = [_WASMTIME + "x86_64-linux-c-api.tar.xz"],
    )
    http_archive(
        name = "wasmtime_c_api_darwin_arm64",
        build_file_content = _WASMTIME_C_API_BUILD,
        sha256 = "fd97ec51d483684f4bd9c5c258e9be38b209ba0c293d7f7c986bd5b231735c37",
        strip_prefix = "wasmtime-v45.0.1-aarch64-macos-c-api",
        urls = [_WASMTIME + "aarch64-macos-c-api.tar.xz"],
    )
    http_archive(
        name = "wasmtime_c_api_windows_x86_64",
        build_file_content = _WASMTIME_C_API_BUILD,
        sha256 = "5d4a18aa9fc216f15f3d38d00cad5442d1a04a77ff27147a319dc2de958ff547",
        strip_prefix = "wasmtime-v45.0.1-x86_64-mingw-c-api",
        urls = [_WASMTIME + "x86_64-mingw-c-api.zip"],
    )

engine = module_extension(implementation = _engine_impl)
