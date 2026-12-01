"""See also basilisp.bzl (basilisp_library) and sister_runtime.bzl."""

"""vs_library — the VS leg of a namespace target (IMPL-PLAN §3.5; W3-C PREP prototype, NOT yet run under Bazel).

Call-site shape is exactly what W3-B's generator emits (claude/bazel-w3-starlark @350289cf, fixture
test-fixtures/build/starlark-mini/src/*/BUILD.bazel): name, ns, srcs, deps, sisters, unit.

The action runs on a PERSISTENT WORKER speaking Bazel's JSON worker protocol: the VS launcher running
//tools:worker.vs (startup args `run <worker.vs>`; Bazel appends --persistent_worker), one WorkRequest per action
from a multiline @flagfile. Multiplex on (requestId echoed). Without worker support the same command runs once per
action (the worker's non-worker fallback). Outputs per target:
    <name>.vsjar/vs/<ns>.vs.leg              the VS-leg artifact (prep: STUB unit record)
    <name>.vsjar/META-INF/vs/artifact.edn    §3.7 artifact manifest
    <name>.vsjar/META-INF/vs/caps.edn        §3.7 caps manifest, caps leaf facts empty-but-present (:pending-w4)
    <name>.vs.unit                           §3.3 unit digest
    <name>.vs.key.edn                        §3.3 action key (engine A's column of the key-equality proof)
The <name>.vsjar/ tree is jar-shaped on purpose: Wave 7's vs_wasm_jar zips it, no re-layout.
"""

load("@rules_java//java/common:java_info.bzl", "JavaInfo")
load(":providers.bzl", "VsInfo")

_WORKER_REQUIREMENTS = {
    # no-sandbox: a sandbox would hand the guest symlinked inputs again (see _guest_copy); the worker strategy is
    # unsandboxed already, this keeps a local fallback the same
    "no-sandbox": "1",
    "supports-workers": "1",
    "supports-multiplex-workers": "1",
    "requires-worker-protocol": "json",
}

# Executor env (VS_ENGINE picks the wasmtime leg). NOT a key input: the converged VS-leg key has :env {} (engine B,
# src/vs/toolchain/repl_build.vs @ integration 9f2bdd2a), so an executor setting cannot split engine A from engine B.
_DECLARED_ENV = {"VS_ENGINE": "wasmtime"}

def _gen_label(label):
    # Outputs and the harness carry the GENERATOR's label text (not a key input). str(label) in Bazel 8 is "@@//pkg:name",
    # which would not join engine A's rows to engine B's and the generator table's.
    # W3-B (build-starlark) writes a build-gen package <pkg> to bazel/gen/<pkg>; the generator's label is //<pkg>:<name>.
    pkg = label.package
    if pkg == "bazel/gen":
        pkg = ""
    elif pkg.startswith("bazel/gen/"):
        pkg = pkg[len("bazel/gen/"):]
    return "//%s:%s" % (pkg, label.name)

def _copy_path(f):
    # an input's short_path under the copy dir: main-repo "src/mini/core.cljc"; external "../repo/x" -> "external/repo/x"
    p = f.short_path
    return "external/" + p[3:] if p.startswith("../") else p

def _guest_copy(ctx, f):
    """A real-file copy of input f under bazel-out, for the worker's WASI guest.

    Bazel stages every source input in the execroot as a SYMLINK to the workspace (or the external repo). The worker
    is a wasm guest (bin/vs: wasmtime, or the C embedder) whose only filesystem is the preopened working directory, and
    WASI refuses a symlink whose target leaves the preopen: slurp('src/mini/core.cljc') answers "No such file or
    directory" (J, 2026-11-29 12:04-12:13 ET; reproduced on the box). expand_template with no substitutions is Bazel's
    own byte copy (no shell, no tool), so the guest reads a real file under bazel-out.
    """
    c = ctx.actions.declare_file("%s.vs_inputs/%s" % (ctx.label.name, _copy_path(f)))
    ctx.actions.expand_template(template = f, output = c, substitutions = {})
    return c

def _vs_library_impl(ctx):
    name = ctx.label.name
    ns = ctx.attr.ns
    artifact = ctx.actions.declare_file("%s.vsjar/vs/%s.vs.leg" % (name, ns))
    artifact_manifest = ctx.actions.declare_file("%s.vsjar/META-INF/vs/artifact.edn" % name)
    caps_manifest = ctx.actions.declare_file("%s.vsjar/META-INF/vs/caps.edn" % name)
    unit_digest = ctx.actions.declare_file("%s.vs.unit" % name)
    action_key = ctx.actions.declare_file("%s.vs.key.edn" % name)

    vs_deps = [d[VsInfo] for d in ctx.attr.deps if VsInfo in d]
    java_deps = [d[JavaInfo] for d in ctx.attr.deps if JavaInfo in d]
    worker_src = ctx.file._worker_src
    src_copies = [_guest_copy(ctx, f) for f in ctx.files.srcs]
    tool_copy = _guest_copy(ctx, worker_src)
    pin_copy = _guest_copy(ctx, ctx.file._vs_pin)

    args = ctx.actions.args()
    args.add("--label", _gen_label(ctx.label))
    args.add("--ns", ns)
    args.add("--unit", ctx.attr.unit)
    args.add_all(src_copies, before_each = "--src")

    # the LOGICAL source paths (project-relative, what engine B keys as :cmd ["vs-leg" <path>]), in --src order
    args.add_all([f.short_path for f in ctx.files.srcs], before_each = "--src-path")
    args.add_all([d.unit_digest for d in vs_deps], before_each = "--dep-unit")

    # each direct dep's caps.edn: its aggregate world enters this target's caps.edn as a declared LEAF FACT (§3.7)
    args.add_all([d.caps_manifest for d in vs_deps], before_each = "--dep-caps")
    args.add("--tool-src", tool_copy)
    args.add("--sister-version-file", pin_copy)
    args.add("--out-artifact", artifact)
    args.add("--out-unit", unit_digest)
    args.add("--out-key", action_key)
    args.add("--out-artifact-manifest", artifact_manifest)
    args.add("--out-caps-manifest", caps_manifest)
    args.use_param_file("@%s", use_always = True)
    args.set_param_file_format("multiline")

    ctx.actions.run(
        executable = ctx.executable._vs,
        # startup args (the worker key): the launcher's verb and the worker program; the @flagfile is the request
        arguments = ["run", worker_src.path, args],
        inputs = depset(
            src_copies + [d.unit_digest for d in vs_deps] + [d.caps_manifest for d in vs_deps] + [worker_src, tool_copy, pin_copy] + ctx.files._worker_lib,
        ),
        tools = ctx.files._vs_tree,
        outputs = [artifact, artifact_manifest, caps_manifest, unit_digest, action_key],
        env = _DECLARED_ENV,
        # HOME (launcher cache), PATH (wasmtime, cc) from the shell env; the declared env overrides it (Bazel 7+
        # --incompatible_merge_fixed_and_default_shell_env); no env enters the key (:env {}).
        use_default_shell_env = True,
        mnemonic = "VsLibrary",
        progress_message = "VS leg %{label}",
        execution_requirements = _WORKER_REQUIREMENTS,
    )

    own = [artifact, artifact_manifest, caps_manifest]
    return [
        DefaultInfo(files = depset(own)),
        VsInfo(
            label = _gen_label(ctx.label),
            ns = ns,
            unit = ctx.attr.unit,
            unit_digest = unit_digest,
            action_key = action_key,
            artifact = artifact,
            artifact_manifest = artifact_manifest,
            caps_manifest = caps_manifest,
            transitive_vsjars = depset(own, transitive = [d.transitive_vsjars for d in vs_deps]),
            transitive_caps = depset([caps_manifest], transitive = [d.transitive_caps for d in vs_deps]),
            java_deps = depset(transitive = [j.transitive_runtime_jars for j in java_deps] +
                                            [d.java_deps for d in vs_deps]),
        ),
        OutputGroupInfo(
            vs_keys = depset([action_key]),
            vs_units = depset([unit_digest]),
            vs_caps = depset([caps_manifest]),
        ),
    ]

vs_library = rule(
    implementation = _vs_library_impl,
    doc = "The VS leg of one namespace target (unit :ns by default).",
    attrs = {
        "ns": attr.string(mandatory = True, doc = "the namespace this target compiles"),
        "srcs": attr.label_list(allow_files = [".vs", ".cljc", ".clj"], doc = "the namespace's source file(s)"),
        "deps": attr.label_list(
            providers = [[VsInfo], [JavaInfo]],
            doc = "vs_library targets this namespace requires, and @deps//:<artifact> java_imports",
        ),
        "sisters": attr.string_list(
            default = ["vs"],
            doc = "the platforms the generator found (#? features). vs_library builds the :vs leg; the others are " +
                  "Wave-4 sister rules' legs and are carried, not built, here",
        ),
        "unit": attr.string(default = "ns", values = ["ns", "record", "lib"], doc = "granularity dial (§3.3)"),
        "caps": attr.string_list_dict(doc = "per-sister capability budget (§3.1 :caps); checked from Wave 4"),
        "_vs": attr.label(
            default = Label("@vs//:tree/bin/vs"),
            allow_single_file = True,
            executable = True,
            cfg = "exec",
            doc = "the VS launcher (bin/vs) of the pinned valuescript tree (@vs, rules_vs//vs:extensions.bzl)",
        ),
        "_vs_tree": attr.label(default = Label("@vs//:vs_tree"), cfg = "exec"),
        "_vs_pin": attr.label(default = Label("@vs//:tree_sha.txt"), allow_single_file = True),
        "_worker_src": attr.label(default = Label("//tools:worker.vs"), allow_single_file = True),
        "_worker_lib": attr.label(default = Label("//tools:worker_srcs")),
    },
)
