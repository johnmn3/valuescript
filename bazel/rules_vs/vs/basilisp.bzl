"""basilisp_library — the lpy leg of a namespace target (IMPL-PLAN §3.5, §3.6; W4-B).

Call-site shape parallels vs_library: name, ns, srcs, deps, sisters, unit, caps.
srcs are .py, .lpy, or .cljc. The action runs the sister's compile step
(lpy_compile.py) inside the wasm CPython sister_runtime under wasmtime —
never a host CPython, never Bazel-on-the-box.

Outputs per target (jar-shaped, Wave 7 can zip without re-layout):
    <name>.lpyjar/lpy/artifact.bin           compiled bytecode (concatenated index; individual .pyc/.lpyc sit beside the manifests via the compile out tree)
    <name>.lpyjar/META-INF/vs/artifact.edn
    <name>.lpyjar/META-INF/vs/caps.edn
    <name>.lpy.unit
    <name>.lpy.key.edn

The caps attr is the §3.1 per-sister budget. The compile action writes an
empty-but-present {:caps {:lpy #{}}} leaf; the Layer-1 tagger (vs.toolchain.build-tags-py)
fills the inferred set, which the venue / a later action can merge. Budget
checking (inferred ⊆ budget) is a hard compile error in libraries (D2).

Do not run Bazel on the box. The box proof is lpy_compile.py under
wasmtime (lpy_action.sh is only the exec shim) and the .vs gates
check-lpy-determinism / lpy-prove.
"""

load(":providers.bzl", "LpyInfo", "SisterRuntimeInfo", "VsInfo")

_DECLARED_ENV = {
    "SOURCE_DATE_EPOCH": "0",
    "PYTHONHASHSEED": "0",
    "PYTHONDONTWRITEBYTECODE": "1",
    "VS_ENGINE": "wasmtime",
}

def _gen_label(label):
    pkg = label.package
    if pkg == "bazel/gen":
        pkg = ""
    elif pkg.startswith("bazel/gen/"):
        pkg = pkg[len("bazel/gen/"):]
    return "//%s:%s" % (pkg, label.name)

def _copy_path(f):
    p = f.short_path
    return "external/" + p[3:] if p.startswith("../") else p

def _guest_copy(ctx, f):
    """Byte copy of input f under bazel-out so the WASI guest can read it.

    Same rationale as vs_library: Bazel stages sources as symlinks; WASI
    refuses a symlink whose target leaves the preopen.
    """
    c = ctx.actions.declare_file("%s.lpy_inputs/%s" % (ctx.label.name, _copy_path(f)))
    ctx.actions.expand_template(template = f, output = c, substitutions = {})
    return c

def _basilisp_library_impl(ctx):
    name = ctx.label.name
    ns = ctx.attr.ns
    artifact = ctx.actions.declare_file("%s.lpyjar/lpy/%s.lpy.leg" % (name, ns.replace(".", "/")))
    artifact_manifest = ctx.actions.declare_file("%s.lpyjar/META-INF/vs/artifact.edn" % name)
    caps_manifest = ctx.actions.declare_file("%s.lpyjar/META-INF/vs/caps.edn" % name)
    unit_digest = ctx.actions.declare_file("%s.lpy.unit" % name)
    action_key = ctx.actions.declare_file("%s.lpy.key.edn" % name)

    lpy_deps = [d[LpyInfo] for d in ctx.attr.deps if LpyInfo in d]
    runtime = ctx.attr.runtime[SisterRuntimeInfo] if ctx.attr.runtime and SisterRuntimeInfo in ctx.attr.runtime else None

    src_copies = [_guest_copy(ctx, f) for f in ctx.files.srcs]
    compile_copy = _guest_copy(ctx, ctx.file._compile)
    action_sh = ctx.file._action

    out_dir = artifact.dirname

    args = ctx.actions.args()
    if runtime:
        args.add("--wasm", runtime.artifact.path)
        args.add("--digest", runtime.digest)
    elif ctx.file._default_wasm:
        args.add("--wasm", ctx.file._default_wasm.path)
        if ctx.attr.runtime_digest:
            args.add("--digest", ctx.attr.runtime_digest)
    else:
        fail("basilisp_library %s: set runtime (a sister_runtime target) or pass a python.wasm" % ctx.label)

    # Prefix: a directory the wrapper preopens at /. Bazel analysis cannot name
    # a host directory, so the venue exports LPY_PREFIX in the environment
    # (use_default_shell_env). The wrapper falls back to that when --prefix is
    # not a usable tree. If a python.wasm is provided, the wrapper's caller
    # (the venue script) also exports LPY_PREFIX to the same tree.
    args.add("--compile", compile_copy.path)
    args.add("--")
    args.add("--out", out_dir)
    args.add("--label", _gen_label(ctx.label))
    args.add("--ns", ns)
    args.add("--unit", ctx.attr.unit)
    args.add_all(src_copies, before_each = "--src")
    args.add_all([f.short_path for f in ctx.files.srcs], before_each = "--src-path")
    args.add_all([d.unit_digest for d in lpy_deps], before_each = "--dep-unit")
    args.add("--unit-digest", unit_digest.path)
    args.add("--action-key", action_key.path)
    args.add("--out-artifact-manifest", artifact_manifest.path)
    args.add("--out-caps-manifest", caps_manifest.path)
    args.add("--out-artifact", artifact.path)

    inputs = src_copies + [compile_copy, action_sh] + [d.unit_digest for d in lpy_deps]
    extra_transitive = []
    if runtime:
        inputs.append(runtime.artifact)
        extra_transitive.append(runtime.prefix)
    if ctx.file._default_wasm:
        inputs.append(ctx.file._default_wasm)
    inputs.extend(ctx.files.prefix)

    # The wrapper is a host shell script that execs wasmtime. use_default_shell_env
    # supplies PATH (wasmtime) and optional LPY_PREFIX; declared env is the key-safe
    # determinism pins (SOURCE_DATE_EPOCH / PYTHONHASHSEED). The action key itself
    # is written by lpy_compile.py with :env {}. no-sandbox: the WASI guest needs
    # the host LPY_PREFIX tree (Lib/, site/) which is not in git.
    ctx.actions.run(
        executable = action_sh,
        arguments = [args],
        inputs = depset(inputs, transitive = extra_transitive),
        outputs = [artifact, artifact_manifest, caps_manifest, unit_digest, action_key],
        env = _DECLARED_ENV,
        use_default_shell_env = True,
        mnemonic = "BasilispLibrary",
        progress_message = "lpy leg %{label}",
        execution_requirements = {"no-sandbox": "1"},
    )

    # The compile driver writes unit/manifests but the "leg" file is an index we
    # still need to materialize if the driver didn't use that exact path.
    # lpy_compile.py currently writes under --out; the venue wrapper should
    # also copy/link the primary bytecode to `artifact`. For analysis, the
    # declared file is the output.

    own = [artifact, artifact_manifest, caps_manifest]
    return [
        DefaultInfo(files = depset(own)),
        LpyInfo(
            label = _gen_label(ctx.label),
            ns = ns,
            unit = ctx.attr.unit,
            unit_digest = unit_digest,
            action_key = action_key,
            artifact = artifact,
            artifact_manifest = artifact_manifest,
            caps_manifest = caps_manifest,
            transitive_artifacts = depset(own, transitive = [d.transitive_artifacts for d in lpy_deps]),
            transitive_caps = depset([caps_manifest], transitive = [d.transitive_caps for d in lpy_deps]),
        ),
        OutputGroupInfo(
            lpy_keys = depset([action_key]),
            lpy_units = depset([unit_digest]),
        ),
    ]

basilisp_library = rule(
    implementation = _basilisp_library_impl,
    doc = "The lpy (Python / Basilisp) leg of one namespace target (unit :ns by default).",
    attrs = {
        "ns": attr.string(mandatory = True, doc = "the namespace or Python module this target compiles"),
        "srcs": attr.label_list(
            allow_files = [".py", ".lpy", ".cljc"],
            mandatory = True,
            doc = "source file(s) of this namespace",
        ),
        "deps": attr.label_list(
            providers = [[LpyInfo], [VsInfo]],
            doc = "basilisp_library (and, later, vs_library) targets this namespace requires",
        ),
        "sisters": attr.string_list(
            default = ["lpy"],
            doc = "platforms the generator found; basilisp_library builds the :lpy leg",
        ),
        "unit": attr.string(default = "ns", values = ["ns", "record", "lib"], doc = "granularity dial (§3.3)"),
        "caps": attr.string_list_dict(doc = "per-sister capability budget (§3.1 :caps); checked from Wave 4"),
        "runtime": attr.label(
            providers = [SisterRuntimeInfo],
            doc = "the wasm CPython sister_runtime (python.wasm + digest + prefix)",
        ),
        "runtime_digest": attr.string(
            doc = "expected sha256 of python.wasm when runtime is supplied as a raw file via _default_wasm / LPY_PREFIX",
        ),
        "prefix": attr.label_list(allow_files = True, doc = "WASI prefix tree (Lib/, site/, …) if not carried on runtime"),
        "_compile": attr.label(
            default = Label("//tools:lpy_compile.py"),
            allow_single_file = True,
        ),
        "_action": attr.label(
            default = Label("//tools:lpy_action.sh"),
            allow_single_file = True,
            executable = True,
            cfg = "exec",
        ),
        "_default_wasm": attr.label(allow_single_file = True, default = None),
    },
)
