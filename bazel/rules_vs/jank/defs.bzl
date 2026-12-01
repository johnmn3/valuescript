"""jank_library — the jank sister leg: DECLARED caps, Layer-2 proof only (IMPL-PLAN §3.6; Wave 4 lane W4-C).

There is NO Layer-1 tagger for jank (§3.6: "Jank — declared in bazel.vs.edn only"). The target's capabilities are
the `caps` attribute's "jank" entry — the bazel.vs.edn §3.1 :caps budget for the :jank leg, validated against the
frozen registry (build-model at generation; build-proof-leg refuses an unregistered declared name again). No inferred
set is computed and none can be: CapsLegInfo.inferred is None. The guarantee is the Layer-2 proof: build_proof over
the built wasm module; the proven set is what ships. If the module's imports exceed the declaration, the _LegProof
action FAILS naming the capability and the import that proved it (W4-D's drift comparison for this leg runs against
the declared set in place of an inferred one).

Two routes, both ending in one wasm32-wasip1 module <name>.wasm (§3.3 native record):

  srcs (jank SOURCE → wasm; W4-C 2026-11-29, John t206u "make jank source link to wasm"):
    1. JankCpp   `jank compile-module --output-target cpp` (jank_runtime = the jank 0.1-alpha compiler, sister_jank,
                 by digest) → the namespace's C++
    2. entry     wasm_runtime's share/jank_wasm_main.cpp.in expanded for `ns` (jank_init_static → core-aot → -main)
    3. JankWasm  clang++ (llvm = wasi-sdk 24) compiles entry + namespace C++ against wasm_runtime's headers and
                 overlay sysroot and links lib/libjank-wasm-runtime.a — jank f3d82d65's AOT runtime built from source
                 for wasm32-wasip1 (recipe: jank/wasm/README.md; sister_jank_wasm, a cached toolchain/runtime target
                 fetched by digest like the glojure runtime — never rebuilt per target)
    4. JankWasmOpt binaryen wasm-opt (wasm_opt = sister_binaryen, by digest): --spill-pointers (bdwgc scans linear
                 memory, not wasm locals) --translate-to-exnref (clang 18 emits legacy EH; wasmtime 45 runs exnref)
    Run: wasmtime run -W exceptions=y <name>.wasm. The runtime alone proves 12 capabilities (jank/wasm/README.md
    "Caps"), so a jank-source target declares at least those.
  cc_srcs (C++ → wasm, the rules_cc half; the C++ proof fixtures use it): one clang++ action, -fno-exceptions.
    Only llvm (wasi-sdk 24) is fetched: the jank_library macro sets the source route's three runtimes only when srcs
    are given (W4C-E venue receipt).
"""

load("//caps:actions.bzl", "CAPS_TOOL_ATTRS", "caps_edn", "proof_action")
load("//caps:providers.bzl", "CapsLegInfo")
load("//sister:providers.bzl", "SisterRuntimeInfo")

# binaryen feature flags for the post-link pass (the module clang 18 emits uses these features).
WASM_OPT_FLAGS = [
    "--enable-exception-handling",
    "--enable-bulk-memory",
    "--enable-mutable-globals",
    "--enable-sign-ext",
    "--enable-nontrapping-float-to-int",
    "--enable-reference-types",
    "--enable-multivalue",
    "--spill-pointers",
    "--translate-to-exnref",
]

# The include roots inside the jank wasm runtime archive (share/include-dirs.txt in the archive, same order).
JANK_WASM_INCLUDE_DIRS = [
    "include/jank",
    "include/folly",
    "include/bdwgc",
    "include/immer",
    "include/zip",
    "include/boost-preprocessor",
    "include/boost-multiprecision",
    "include/stduuid",
    "include/json",
]

def _gen_label(label):
    return "//%s:%s" % (label.package, label.name)

def jank_load_fn(ns):
    """jank's module::module_to_load_function for the namespaces jank_library accepts.

    Args:
      ns: the namespace, [A-Za-z0-9._-] only.

    Returns:
      "jank_load_" + ns with "." and "-" munged to "_" (w4c.over-import → jank_load_w4c_over_import).
    """
    for c in ns.elems():
        if not (c.isalnum() or c in ".-_"):
            fail("jank_library ns %r: only [A-Za-z0-9._-] namespaces are supported (jank munging is not modelled)" % ns)
    return "jank_load_" + ns.replace(".", "_").replace("-", "_")

def _ns_file_suffix(ns):
    return ns.replace(".", "/").replace("-", "_") + ".jank"

def _module_root(ctx, label_text):
    suffix = _ns_file_suffix(ctx.attr.ns)
    for f in ctx.files.srcs:
        if f.path.endswith("/" + suffix) or f.path == suffix:
            return f.path[:len(f.path) - len(suffix)].rstrip("/") or "."
    fail("jank_library %s: no src is the file of ns %s (expected …/%s)" % (label_text, ctx.attr.ns, suffix))

def _runtime_file(rt, basename, label_text):
    for f in rt.files.to_list():
        if f.basename == basename:
            return f
    fail("jank_library %s: the jank wasm runtime %s ships no %s" % (label_text, rt.digest, basename))

def _jank_source_module(ctx, label_text, llvm):
    name = ctx.label.name
    if not ctx.attr.ns:
        fail("jank_library %s has jank srcs but no ns" % label_text)
    for attr_name in ["jank_runtime", "wasm_runtime", "wasm_opt"]:
        if not getattr(ctx.attr, attr_name):
            fail("jank_library %s has jank srcs but no %s (a source-route sister_runtime)" % (label_text, attr_name))
    jrt = ctx.attr.jank_runtime[SisterRuntimeInfo]
    wrt = ctx.attr.wasm_runtime[SisterRuntimeInfo]
    wopt = ctx.attr.wasm_opt[SisterRuntimeInfo]

    # 1. jank → C++
    outdir = ctx.actions.declare_directory("%s.jank_cpp" % name)

    # jank builds its precompiled header under $HOME/.cache/jank on first run (jank::util::build_pch). A Bazel action
    # has no HOME (W4C-E2 venue receipt 6671020442, J 10:52 PM ET: "cannot create directories: Permission denied
    # [/.cache/jank/…]"), so the action gets its own writable HOME: a declared directory, cwd-relative (box hand-run
    # 2026-11-29: HOME=/ reproduces the error; HOME=<relative dir> builds the PCH and emits byte-identical C++).
    home = ctx.actions.declare_directory("%s.jank_home" % name)
    ctx.actions.run(
        executable = jrt.entry,
        arguments = [
            "--module-path",
            _module_root(ctx, label_text),
            "--output-target",
            "cpp",
            "-O0",
            "--no-debug",
            "--target-dir",
            outdir.path,
            "compile-module",
            ctx.attr.ns,
        ],
        inputs = depset(ctx.files.srcs, transitive = [jrt.files]),
        outputs = [outdir, home],
        env = {"HOME": home.path},
        mnemonic = "JankCpp",
        progress_message = "jank → C++ %{label}",
    )

    # 2. the entry point
    entry = ctx.actions.declare_file("%s.jank_entry.cpp" % name)
    ctx.actions.expand_template(
        template = _runtime_file(wrt, "jank_wasm_main.cpp.in", label_text),
        output = entry,
        substitutions = {"@JANK_MODULE@": ctx.attr.ns, "@JANK_LOAD_FN@": jank_load_fn(ctx.attr.ns)},
    )

    # 3. compile + link against the jank wasm runtime
    root = wrt.entry.dirname  # the archive root (entry = MANIFEST.edn)
    legacy = ctx.actions.declare_file("%s.legacy-eh.wasm" % name)
    args = ctx.actions.args()
    args.add_all(["--target=wasm32-wasip1", "--sysroot=%s/sysroot" % root, "-no-canonical-prefixes"])
    for d in JANK_WASM_INCLUDE_DIRS:
        args.add_all(["-isystem", "%s/%s" % (root, d)])
    args.add("@%s/share/cflags.txt" % root)
    args.add_all(ctx.attr.copts)
    args.add(entry)
    args.add_all([outdir], expand_directories = True)
    args.add("%s/lib/libjank-wasm-runtime.a" % root)
    args.add("@%s/share/ldflags.txt" % root)
    args.add("-o", legacy)
    ctx.actions.run(
        executable = llvm.entry,
        arguments = [args],
        inputs = depset([entry, outdir], transitive = [llvm.files, wrt.files]),
        outputs = [legacy],
        mnemonic = "JankWasm",
        progress_message = "jank leg wasm (clang %s, jank wasm runtime %s) %%{label}" % (llvm.version, wrt.version),
    )

    # 4. binaryen post-link
    module = ctx.actions.declare_file("%s.wasm" % name)
    ctx.actions.run(
        executable = wopt.entry,
        arguments = [legacy.path] + WASM_OPT_FLAGS + ["-o", module.path],
        inputs = depset([legacy], transitive = [wopt.files]),
        outputs = [module],
        mnemonic = "JankWasmOpt",
        progress_message = "wasm-opt %s (spill-pointers, exnref) %%{label}" % wopt.version,
    )
    return module, [jrt, wrt, wopt]

def _cc_module(ctx, llvm):
    name = ctx.label.name
    cpp = list(ctx.files.cc_srcs)
    module = ctx.actions.declare_file("%s.wasm" % name)
    sysroot = llvm.entry.dirname + "/../share/wasi-sysroot"

    # libc++ by explicit -isystem (W4C-E venue receipt, J 9:29 PM ET: "'cstdio' file not found"). clang 18's wasm
    # toolchain adds <sysroot>/include/wasm32-wasip1/c++/v1 only after detecting the libc++ version from the EMPTY
    # directory <sysroot>/include/c++/v1 — and a Bazel sandbox has no empty directories (inputs are files), so the
    # path was never searched although every header is an input (llvm.files = the whole fetched tree). Reproduced on
    # the box in a file-symlink forest of the pinned tarball; with the -isystem below it compiles.
    libcxx = [f for f in llvm.files.to_list() if f.path.endswith("/share/wasi-sysroot/include/wasm32-wasip1/c++/v1/cstdio")]
    if not libcxx:
        fail("jank_library %s: the llvm sister_runtime %s ships no wasm32-wasip1 libc++ headers" % (_gen_label(ctx.label), llvm.digest))
    args = ctx.actions.args()
    args.add_all(["--target=wasm32-wasip1", "--sysroot=" + sysroot, "-O2", "-fno-exceptions", "-s"])
    args.add_all(["-isystem", libcxx[0].dirname])
    args.add_all(ctx.attr.copts)
    args.add("-o", module)
    args.add_all(cpp)
    ctx.actions.run(
        executable = llvm.entry,
        arguments = [args],
        inputs = depset(cpp, transitive = [llvm.files]),
        outputs = [module],
        mnemonic = "JankWasm",
        progress_message = "jank leg wasm (clang %s) %%{label}" % llvm.version,
    )
    return module

def _jank_library_impl(ctx):
    name = ctx.label.name
    label_text = _gen_label(ctx.label)
    if "jank" not in ctx.attr.caps:
        fail("jank_library %s declares no caps[\"jank\"] — jank has no Layer-1 tagger; declare the leg's caps" % label_text)
    if ctx.files.srcs and ctx.files.cc_srcs:
        fail("jank_library %s: give srcs (jank source → wasm) or cc_srcs (C++ → wasm), not both" % label_text)
    llvm = ctx.attr.llvm[SisterRuntimeInfo]

    runtimes = []
    if ctx.files.srcs:
        module, runtimes = _jank_source_module(ctx, label_text, llvm)
    else:
        module = _cc_module(ctx, llvm)

    declared = ctx.actions.declare_file("%s.declared.edn" % name)
    ctx.actions.write(declared, caps_edn({"jank": ctx.attr.caps["jank"]}))
    proof = ctx.actions.declare_file("%s.proof.edn" % name)
    proof_action(ctx, label_text, "jank", module, declared, "declared", proof)

    manifest = ctx.actions.declare_file("%s.legjar/META-INF/vs/artifact.edn" % name)
    sisters = "".join([
        "\n  {:runtime \"%s\" :version \"%s\" :platform \"%s\" :digest \"%s\"}" % (r.sister, r.version, r.platform, r.digest)
        for r in runtimes
    ])
    ctx.actions.write(manifest, (
        "{:label \"%s\" :leg :jank :unit :%s :tagger :none :route :%s\n" +
        " :toolchain {:runtime \"%s\" :version \"%s\" :platform \"%s\" :digest \"%s\"}\n" +
        " :sisters [%s]\n" +
        " :native-record \"%s\"}\n"
    ) % (
        label_text,
        ctx.attr.unit,
        "jank-source" if ctx.files.srcs else "cc",
        llvm.sister,
        llvm.version,
        llvm.platform,
        llvm.digest,
        sisters,
        module.short_path,
    ))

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

_jank_library = rule(
    implementation = _jank_library_impl,
    doc = "A jank target: declared caps, Layer-2 proof only (no tagger exists for the leg). srcs = jank source → wasm.",
    attrs = dict({
        "ns": attr.string(doc = "the jank namespace srcs define (compile-module's argument; srcs route)"),
        "srcs": attr.label_list(allow_files = [".jank", ".cljc"]),
        "cc_srcs": attr.label_list(allow_files = [".cpp", ".cc", ".c"]),
        "copts": attr.string_list(),
        "caps": attr.string_list_dict(mandatory = True, doc = "§3.1 per-sister budget; the \"jank\" entry is the declared set"),
        "unit": attr.string(default = "ns", values = ["ns", "record", "lib"]),
        "jank_runtime": attr.label(
            providers = [SisterRuntimeInfo],
            cfg = "exec",
            doc = "the jank compiler (0.1-alpha deb) — host code generator for the srcs route",
        ),
        "wasm_runtime": attr.label(
            providers = [SisterRuntimeInfo],
            cfg = "exec",
            doc = "jank's AOT runtime built for wasm32-wasip1 (lib + headers + overlay sysroot + entry template)",
        ),
        "wasm_opt": attr.label(
            providers = [SisterRuntimeInfo],
            cfg = "exec",
            doc = "binaryen wasm-opt (sister_binaryen) — the srcs route's post-link pass",
        ),
        "llvm": attr.label(default = Label("@sister_wasi_sdk//:runtime"), providers = [SisterRuntimeInfo], cfg = "exec"),
    }, **CAPS_TOOL_ATTRS),
)

# The source route's three runtimes. They are set ONLY when srcs are given (W4C-E venue receipt, J 6:26 PM ET:
# with these as attr defaults every jank_library, the cc route too, made Bazel fetch the jank deb, the jank wasm
# runtime and binaryen, and the cc-route target jank_declared_ok failed at the sister_jank fetch).
_SOURCE_ROUTE_RUNTIMES = {
    "jank_runtime": Label("@sister_jank//:runtime"),
    "wasm_runtime": Label("@sister_jank_wasm//:runtime"),
    "wasm_opt": Label("@sister_binaryen//:runtime"),
}

def jank_library(name, srcs = [], cc_srcs = [], **kwargs):
    """A jank target: declared caps, Layer-2 proof only (no Layer-1 tagger exists for the leg).

    srcs = jank source → wasm (fetches the jank compiler, the jank wasm runtime and binaryen by digest);
    cc_srcs = C++ → wasm (fetches only llvm = wasi-sdk 24). Explicit runtime attributes win over the defaults.

    Args:
      name: the target name.
      srcs: jank sources (.jank/.cljc); the source route.
      cc_srcs: C++ sources; the cc route.
      **kwargs: the remaining _jank_library attributes (caps, ns, copts, unit, llvm, jank_runtime, …).
    """
    if srcs:
        for attr_name, default in _SOURCE_ROUTE_RUNTIMES.items():
            if kwargs.get(attr_name) == None:
                kwargs[attr_name] = default
    _jank_library(name = name, srcs = srcs, cc_srcs = cc_srcs, **kwargs)
