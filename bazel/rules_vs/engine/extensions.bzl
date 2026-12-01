"""The native engine's pinned downloads (//engine), a module extension so MODULE.bazel keeps only the sister pins:
the Endive jar, the wasmtime c-api per platform, and llvm-mingw (the Windows half of the engine's LLVM toolchain).

engine = use_extension("//engine:extensions.bzl", "engine")
use_repo(engine, "endive_wasm_jar", "llvm_mingw", "wasmtime_c_api_darwin_arm64", "wasmtime_c_api_linux_x86_64", "wasmtime_c_api_windows_x86_64")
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

# llvm-mingw 20261117 (mstorsjo/llvm-mingw), the Linux-hosted x86_64 build: LLVM clang + lld + the mingw-w64 UCRT
# runtime, cross-compiling to x86_64-w64-mingw32 (no MSVC). sha256 = the release asset's digest (GitHub release API,
# read 2026-11-30 10:00 PM ET). Its BUILD declares the cc_toolchain (config: //engine/llvm_mingw:config.bzl).
_LLVM_MINGW_BUILD = """
load("@rules_vs//engine/llvm_mingw:config.bzl", "llvm_mingw_toolchain_config")
load("@rules_cc//cc:defs.bzl", "cc_toolchain")

filegroup(
    name = "all_files",
    srcs = glob(["**"], exclude = ["**/*.py"]),
)

llvm_mingw_toolchain_config(
    name = "config",
    root = "%package(@llvm_mingw//)%",
)

cc_toolchain(
    name = "cc_toolchain",
    all_files = ":all_files",
    ar_files = ":all_files",
    as_files = ":all_files",
    compiler_files = ":all_files",
    dwp_files = ":all_files",
    linker_files = ":all_files",
    objcopy_files = ":all_files",
    strip_files = ":all_files",
    toolchain_config = ":config",
)

toolchain(
    name = "toolchain",
    exec_compatible_with = ["@platforms//os:linux", "@platforms//cpu:x86_64"],
    target_compatible_with = ["@platforms//os:windows", "@platforms//cpu:x86_64"],
    toolchain = ":cc_toolchain",
    toolchain_type = "@bazel_tools//tools/cpp:toolchain_type",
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
        name = "llvm_mingw",
        build_file_content = _LLVM_MINGW_BUILD,
        sha256 = "e7a15a49a2ea95e9f3d8a9d0cfabe5052a4b10fb4777cc54de5a8c27b64bb701",
        strip_prefix = "llvm-mingw-20261117-ucrt-ubuntu-22.04-x86_64",
        urls = ["https://github.com/mstorsjo/llvm-mingw/releases/download/20261117/llvm-mingw-20261117-ucrt-ubuntu-22.04-x86_64.tar.xz"],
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
