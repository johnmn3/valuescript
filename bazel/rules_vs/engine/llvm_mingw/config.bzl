"""cc_toolchain_config for llvm-mingw (mstorsjo/llvm-mingw): LLVM clang + lld, target x86_64-w64-mingw32 (UCRT).

Used by the @llvm_mingw repo's BUILD (//engine:extensions.bzl). Exec: linux_x86_64 (the release's ubuntu-22.04-x86_64
build). Target: windows_x86_64. Executables get .exe; links are static (-static) so vs.exe carries no mingw DLL.
"""

load("@rules_cc//cc:action_names.bzl", "ACTION_NAMES")
load("@rules_cc//cc/common:cc_common.bzl", "cc_common")
load("@rules_cc//cc/toolchains:cc_toolchain_config_info.bzl", "CcToolchainConfigInfo")
load(
    "@rules_cc//cc:cc_toolchain_config_lib.bzl",
    "artifact_name_pattern",
    "feature",
    "flag_group",
    "flag_set",
    "tool_path",
)

_TRIPLE = "x86_64-w64-mingw32"

_COMPILE = [
    ACTION_NAMES.c_compile,
    ACTION_NAMES.cpp_compile,
    ACTION_NAMES.assemble,
    ACTION_NAMES.preprocess_assemble,
]

_LINK = [
    ACTION_NAMES.cpp_link_executable,
    ACTION_NAMES.cpp_link_dynamic_library,
    ACTION_NAMES.cpp_link_nodeps_dynamic_library,
]

def _impl(ctx):
    root = ctx.attr.root
    tools = [tool_path(name = n, path = p) for n, p in [
        ("gcc", "bin/%s-clang" % _TRIPLE),
        ("cpp", "bin/%s-clang" % _TRIPLE),
        ("ld", "bin/ld.lld"),
        ("ar", "bin/llvm-ar"),
        ("nm", "bin/llvm-nm"),
        ("objdump", "bin/llvm-objdump"),
        ("strip", "bin/llvm-strip"),
        ("gcov", "bin/llvm-cov"),
    ]]
    features = [
        feature(
            name = "default_compile_flags",
            enabled = True,
            flag_sets = [flag_set(actions = _COMPILE, flag_groups = [flag_group(flags = [
                "-no-canonical-prefixes",
                "-Wno-builtin-macro-redefined",
                "-D__DATE__=\"redacted\"",
                "-D__TIMESTAMP__=\"redacted\"",
                "-D__TIME__=\"redacted\"",
            ])])],
        ),
        feature(
            name = "default_link_flags",
            enabled = True,
            flag_sets = [flag_set(actions = _LINK, flag_groups = [flag_group(flags = [
                "-fuse-ld=lld",
                "-static",
            ])])],
        ),
    ]
    return cc_common.create_cc_toolchain_config_info(
        ctx = ctx,
        toolchain_identifier = "llvm-mingw-" + _TRIPLE,
        host_system_name = "x86_64-unknown-linux-gnu",
        target_system_name = _TRIPLE,
        target_cpu = "x64_windows",
        target_libc = "ucrt",
        compiler = "clang",
        abi_version = "unknown",
        abi_libc_version = "unknown",
        tool_paths = tools,
        features = features,
        artifact_name_patterns = [
            artifact_name_pattern(category_name = "executable", prefix = "", extension = ".exe"),
        ],
        cxx_builtin_include_directories = [
            "%s/include" % root,
            "%s/%s/include" % (root, _TRIPLE),
            "%s/lib/clang" % root,
            "%s/generic-w64-mingw32/include" % root,
        ],
    )

llvm_mingw_toolchain_config = rule(
    implementation = _impl,
    attrs = {"root": attr.string(mandatory = True, doc = "%package(…)% of the unpacked release, for the builtin include dirs")},
    provides = [CcToolchainConfigInfo],
)
