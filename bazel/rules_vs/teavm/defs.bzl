"""teavm_runtime + teavm_library — the TeaVM leg (IMPL-PLAN §3.5/§3.6/§3.7; lane W4-A). Venue-only: never run on hatch.

teavm_library compiles a Java target's TeaVM leg to a wasm-gc module through the sister fork, then emits, as named
outputs, the SHIM INDEX (the module's crossing calls attributed to JDK API — data, checked in with the artifact, packed
by vs_wasm_jar) and the Layer-1 INFERRED caps (vs.toolchain.build-tags-java over the index and
src/vs/toolchain/build_tags_java.edn). Actions:
    1. expand_template  <name>.teavm_src/<pkg>/<Class>__TeavmEntry.java  (TeaVM compiles from a main class; a library
                        has none — the entry calls the `entry` statement, so the reachable set is the library's)
    2. javac            (rules_java toolchain) srcs + entry -> <name>.teavm.jar
    3. TeaVMRunner      -t wasm-gc -O 2 against the runtime's classpath -> <name>.teavm/classes.wasm
    4. teavm_shim.vs    (the VS launcher, like vs_library's worker) -> <name>.teavm.shim.edn, <name>.teavm.caps.edn
The action/cache unit defaults to the namespace (`unit = "ns"`); `lib` is for cold vendored subtrees.

DETERMINISM (§4.1, §7): _TIER3_ADMITTED records the build-twice result for this sister. While False, every TeaVM action
carries no-remote-cache (tier-2-only). W4-A box measurement 2026-11-29 (lanes/w4a/REPORT.md): see the constant.
"""

load("@rules_java//java/common:java_common.bzl", "java_common")
load("@rules_java//java/common:java_info.bzl", "JavaInfo")
load(":providers.bzl", "TeavmInfo", "TeavmRuntimeInfo")

# Build-twice (different dirs, reversed javac source order, fresh JVMs) on the W4-A box harness, 2026-11-29, runtime
# 0068983c: the §4.2 fixture mini.TimeFiles -> classes.wasm da4e62f8de42… (122,848 B) both builds; the probe ->
# 7e4901403cb0… (124,454 B) both builds. Admitted to tier 3 on that evidence; the venue Bazel run is the receipt
# (JOB W4A-1). Flip to False on any mismatch: the actions then carry no-remote-cache.
_TIER3_ADMITTED = True

_NO_REMOTE = {"no-remote-cache": "1", "no-remote": "1"}

def _exec_reqs():
    return {} if _TIER3_ADMITTED else dict(_NO_REMOTE)

def _gen_label(label):
    return "//%s:%s" % (label.package, label.name)

def _teavm_runtime_impl(ctx):
    return [TeavmRuntimeInfo(
        classpath = depset(ctx.files.jars),
        version = ctx.attr.version,
        pin = ctx.attr.pin,
    )]

teavm_runtime = rule(
    implementation = _teavm_runtime_impl,
    doc = "Adapts the W3-D sister_runtime TeaVM artifact (the fork's module jars, fetched by digest) to TeavmRuntimeInfo.",
    attrs = {
        "jars": attr.label_list(allow_files = [".jar"], mandatory = True),
        "version": attr.string(mandatory = True),
        "pin": attr.string(mandatory = True),
    },
)

def _guest_copy(ctx, f, sub):
    # a real-file copy under bazel-out for the VS launcher's WASI guest (vs_library's _guest_copy: Bazel stages inputs
    # as symlinks that leave the guest's preopen)
    c = ctx.actions.declare_file("%s.teavm_inputs/%s" % (ctx.label.name, sub))
    ctx.actions.expand_template(template = f, output = c, substitutions = {})
    return c

def _teavm_library_impl(ctx):
    name = ctx.label.name
    rt = ctx.attr.runtime[TeavmRuntimeInfo]
    main = ctx.attr.main_class
    pkg = main.rpartition(".")[0]
    simple = main.rpartition(".")[2]
    entry_simple = simple + "__TeavmEntry"

    # 1. the entry class
    entry = ctx.actions.declare_file("%s.teavm_src/%s/%s.java" % (name, pkg.replace(".", "/"), entry_simple))
    ctx.actions.expand_template(
        template = ctx.file._entry_tpl,
        output = entry,
        substitutions = {"@PKG@": pkg, "@CLASS@": simple, "@ENTRY@": entry_simple, "@BODY@": ctx.attr.entry},
    )

    # 2. javac (rules_java toolchain)
    jar = ctx.actions.declare_file("%s.teavm.jar" % name)
    java_info = java_common.compile(
        ctx,
        source_files = ctx.files.srcs + [entry],
        output = jar,
        java_toolchain = ctx.toolchains["@bazel_tools//tools/jdk:toolchain_type"].java,
        deps = [d[JavaInfo] for d in ctx.attr.deps if JavaInfo in d],
    )

    # 3. TeaVM -> wasm-gc
    wasm = ctx.actions.declare_file("%s.teavm/classes.wasm" % name)
    java_rt = ctx.toolchains["@bazel_tools//tools/jdk:runtime_toolchain_type"].java_runtime
    cp = depset([jar], transitive = [rt.classpath, java_info.transitive_runtime_jars])
    targs = ctx.actions.args()
    targs.add_joined("-cp", cp, join_with = ctx.configuration.host_path_separator)
    targs.add("org.teavm.cli.TeaVMRunner")
    targs.add_all(["-t", "wasm-gc", "-O", str(ctx.attr.opt)])
    targs.add("-d", wasm.dirname)
    targs.add("%s.%s" % (pkg, entry_simple))
    ctx.actions.run(
        executable = java_rt.java_executable_exec_path,
        arguments = [targs],
        inputs = depset([jar], transitive = [cp, java_rt.files]),
        outputs = [wasm],
        mnemonic = "TeavmCompile",
        progress_message = "TeaVM leg %{label}",
        execution_requirements = _exec_reqs(),
    )

    # 4. shim index + Layer-1 inferred caps (a .vs tool on the VS launcher)
    shim = ctx.actions.declare_file("%s.teavm.shim.edn" % name)
    caps = ctx.actions.declare_file("%s.teavm.caps.edn" % name)
    tool = _guest_copy(ctx, ctx.file._shim_tool, "teavm_shim.vs")
    table = _guest_copy(ctx, ctx.file._table, "build_tags_java.edn")
    wasm_copy = _guest_copy(ctx, wasm, "classes.wasm")
    ctx.actions.run(
        executable = ctx.executable._vs,
        arguments = ["run", tool.path, wasm_copy.path, _gen_label(ctx.label), table.path, shim.path, caps.path],
        inputs = depset([tool, table, wasm_copy]),
        tools = ctx.files._vs_tree,
        outputs = [shim, caps],
        env = {"VS_ENGINE": "wasmtime"},
        use_default_shell_env = True,
        mnemonic = "TeavmShimIndex",
        progress_message = "TeaVM shim index %{label}",
        execution_requirements = dict({"no-sandbox": "1"}, **_exec_reqs()),
    )

    return [
        DefaultInfo(files = depset([wasm, shim, caps])),
        TeavmInfo(
            label = _gen_label(ctx.label),
            unit = ctx.attr.unit,
            wasm = wasm,
            shim_index = shim,
            caps = caps,
            tier3 = _TIER3_ADMITTED,
        ),
        OutputGroupInfo(teavm_shim = depset([shim]), teavm_caps = depset([caps])),
    ]

teavm_library = rule(
    implementation = _teavm_library_impl,
    doc = "The TeaVM leg of a Java target: wasm-gc module + shim index + Layer-1 inferred caps (unit :ns default).",
    attrs = {
        "srcs": attr.label_list(allow_files = [".java"], mandatory = True),
        "deps": attr.label_list(providers = [[JavaInfo]]),
        "main_class": attr.string(mandatory = True, doc = "the library class the entry roots, e.g. mini.TimeFiles"),
        "entry": attr.string(mandatory = True, doc = "one Java statement: the entry's body (calls the library's surface)"),
        "opt": attr.int(default = 2, values = [1, 2, 3]),
        "unit": attr.string(default = "ns", values = ["ns", "record", "lib"], doc = "granularity dial (§3.3)"),
        "caps": attr.string_list_dict(doc = "per-sister capability budget (§3.1 :caps); enforced by W4-D"),
        "runtime": attr.label(mandatory = True, providers = [TeavmRuntimeInfo], cfg = "exec"),
        "_entry_tpl": attr.label(default = Label("//teavm:entry.java.tpl"), allow_single_file = True),
        "_shim_tool": attr.label(default = Label("//tools:teavm_shim.vs"), allow_single_file = True),
        "_table": attr.label(default = Label("@vs//:tree/src/vs/toolchain/build_tags_java.edn"), allow_single_file = True),
        "_vs": attr.label(default = Label("@vs//:tree/bin/vs"), allow_single_file = True, executable = True, cfg = "exec"),
        "_vs_tree": attr.label(default = Label("@vs//:vs_tree"), cfg = "exec"),
    },
    toolchains = ["@bazel_tools//tools/jdk:toolchain_type", "@bazel_tools//tools/jdk:runtime_toolchain_type"],
    fragments = ["java"],
)
