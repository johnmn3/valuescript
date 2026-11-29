"""jank_library — the jank sister leg: DECLARED caps, Layer-2 proof only (IMPL-PLAN §3.6; Wave 4 lane W4-C).

There is NO Layer-1 tagger for jank (§3.6: "Jank — declared in bazel.vs.edn only"). The target's capabilities are
the `caps` attribute's "jank" entry — the bazel.vs.edn §3.1 :caps budget for the :jank leg, validated against the
frozen registry (build-model at generation; build-proof-leg refuses an unregistered declared name again). No inferred
set is computed and none can be: CapsLegInfo.inferred is None. The guarantee is the Layer-2 proof: build_proof over
the built wasm module; the proven set is what ships. If the module's imports exceed the declaration, the _LegProof
action FAILS naming the capability and the import that proved it (W4-D's drift comparison for this leg runs against
the declared set in place of an inferred one).

Build shape (the Wave 4 row: rules_cc/foreign_cc shape; LLVM as a cached toolchain target):
  srcs     jank namespaces → `jank compile-module --output-target cpp` (the jank sister_runtime, by digest) → C++
  cc_srcs  C++ compiled directly (the rules_cc half; the proof fixtures use it)
  llvm     the LLVM toolchain as a sister_runtime fetched by digest: wasi-sdk 24 (clang 18.1.2, wasm32-wasip1 sysroot;
           sha256 c6c38aab… re-derived 2026-11-29 = specs/sister/lpy/SOURCES) — built once, cached in the CAS, never
           rebuilt per target. One clang++ action compiles + links the module: <name>.wasm (§3.3 native record).

MEASURED (W4-C, 2026-11-29 ET, box): jank 0.1-alpha (official deb, the box's ~/.local/bin/jank) emits C++ or native
objects only (--output-target cpp|object); its runtime (libjank, Boehm GC, LLVM/Clang for JIT) has no wasm32 build,
and upstream jank documents no wasm target. The srcs → C++ → wasm route is therefore wired here but cannot link a
real jank namespace to wasm until a wasm32 jank runtime exists; the cc_srcs route (and the gate fixtures) builds today.
"""

load("//caps:actions.bzl", "CAPS_TOOL_ATTRS", "caps_edn", "proof_action")
load("//caps:providers.bzl", "CapsLegInfo")
load("//sister:providers.bzl", "SisterRuntimeInfo")

def _gen_label(label):
    return "//%s:%s" % (label.package, label.name)

def _jank_library_impl(ctx):
    name = ctx.label.name
    label_text = _gen_label(ctx.label)
    if "jank" not in ctx.attr.caps:
        fail("jank_library %s declares no caps[\"jank\"] — jank has no Layer-1 tagger; declare the leg's caps" % label_text)
    llvm = ctx.attr.llvm[SisterRuntimeInfo]

    cpp = list(ctx.files.cc_srcs)
    if ctx.files.srcs:
        if not ctx.attr.jank_runtime:
            fail("jank_library %s has jank srcs but no jank_runtime" % label_text)
        jrt = ctx.attr.jank_runtime[SisterRuntimeInfo]
        outdir = ctx.actions.declare_directory("%s.jank_cpp" % name)
        ctx.actions.run(
            executable = jrt.entry,
            arguments = [
                "--module-path",
                ctx.files.srcs[0].dirname,
                "--output-target",
                "cpp",
                "--target-dir",
                outdir.path,
                "compile-module",
                ctx.attr.ns,
            ],
            inputs = depset(ctx.files.srcs, transitive = [jrt.files]),
            outputs = [outdir],
            mnemonic = "JankCpp",
            progress_message = "jank → C++ %{label}",
        )
        cpp.append(outdir)

    module = ctx.actions.declare_file("%s.wasm" % name)
    clang = llvm.entry
    sysroot = clang.dirname + "/../share/wasi-sysroot"
    args = ctx.actions.args()
    args.add_all(["--target=wasm32-wasip1", "--sysroot=" + sysroot, "-O2", "-fno-exceptions", "-s"])
    args.add_all(ctx.attr.copts)
    args.add("-o", module)
    args.add_all(cpp, expand_directories = True)
    ctx.actions.run(
        executable = clang,
        arguments = [args],
        inputs = depset(cpp, transitive = [llvm.files]),
        outputs = [module],
        mnemonic = "JankWasm",
        progress_message = "jank leg wasm (clang %s) %%{label}" % llvm.version,
    )

    declared = ctx.actions.declare_file("%s.declared.edn" % name)
    ctx.actions.write(declared, caps_edn({"jank": ctx.attr.caps["jank"]}))
    proof = ctx.actions.declare_file("%s.proof.edn" % name)
    proof_action(ctx, label_text, "jank", module, declared, "declared", proof)

    manifest = ctx.actions.declare_file("%s.legjar/META-INF/vs/artifact.edn" % name)
    ctx.actions.write(manifest, (
        "{:label \"%s\" :leg :jank :unit :%s :tagger :none\n" +
        " :toolchain {:runtime \"%s\" :version \"%s\" :platform \"%s\" :digest \"%s\"}\n" +
        " :native-record \"%s\"}\n"
    ) % (label_text, ctx.attr.unit, llvm.sister, llvm.version, llvm.platform, llvm.digest, module.short_path))

    own = [module, declared, proof, manifest]
    return [
        DefaultInfo(files = depset(own)),
        CapsLegInfo(
            label = label_text,
            leg = "jank",
            importpath = "",
            inferred = None,
            declared = declared,
            proof = proof,
            module = module,
            native_record = module,
        ),
        OutputGroupInfo(caps = depset([declared, proof]), modules = depset([module])),
    ]

jank_library = rule(
    implementation = _jank_library_impl,
    doc = "A jank target: declared caps, Layer-2 proof only (no tagger exists for the leg).",
    attrs = dict({
        "ns": attr.string(doc = "the jank namespace srcs define (compile-module's argument)"),
        "srcs": attr.label_list(allow_files = [".jank", ".cljc"]),
        "cc_srcs": attr.label_list(allow_files = [".cpp", ".cc", ".c"]),
        "copts": attr.string_list(),
        "caps": attr.string_list_dict(mandatory = True, doc = "§3.1 per-sister budget; the \"jank\" entry is the declared set"),
        "unit": attr.string(default = "ns", values = ["ns", "record", "lib"]),
        "jank_runtime": attr.label(providers = [SisterRuntimeInfo], cfg = "exec"),
        "llvm": attr.label(default = Label("@sister_wasi_sdk//:runtime"), providers = [SisterRuntimeInfo], cfg = "exec"),
    }, **CAPS_TOOL_ATTRS),
)
