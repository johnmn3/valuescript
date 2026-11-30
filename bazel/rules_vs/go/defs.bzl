"""glojure_library / glojure_program — the Go/glojure sister leg (IMPL-PLAN §3.5, §3.6; Wave 4 lane W4-C).

Shape (the Wave 4 row: rules_go + the Gazelle-analog generation; caps Layer 1 + Layer 2):
  glojure_library(name, importpath, srcs, deps, go_deps, glj_srcs, glojure_runtime, unit, fail_on_findings)
    <name>_go    rules_go go_library (goos/goarch from the configuration; srcs + glj_srcs embedded as embedsrcs)
    <name>       _glojure_leg: the Go Layer-1 tagger action (toolchain/build-tags-go.vs over build_tags_go.edn) →
                 <name>.caps.edn, the target's INFERRED caps in the §3.1 per-sister budget-map shape
                 ({:caps {:glojure #{…}}}); the §3.3 native record = the package's export data (GoArchive);
                 <name>.legjar/META-INF/vs/{artifact,caps}.edn (§3.7 jar-shaped, as vs_library's .vsjar).
  glojure_program(name, srcs, deps, go_deps, …)
    <name>_wasm  rules_go go_binary, goos = "wasip1", goarch = "wasm" — the leg's built module
    <name>       _glojure_leg as above PLUS the Layer-2 proof action (toolchain/build-proof-leg.vs: build_proof over
                 the module, drift rule proven ⊆ inferred; proven ⊄ inferred fails the build naming the capability
                 and the import that proved it) → <name>.proof.edn.

Findings (os/exec, syscall, plugin, cgo, unsafe, table gaps) FAIL the tagger action by default (fail_on_findings):
a finding is build-visible, never a tag. The os/exec negative fixture sets fail_on_findings = False and asserts the
finding from <name>.caps.edn instead.

go modules (`@go`): the Gazelle-analog renders go_library targets at FETCH from bazel.lock.edn pins (§3.5:
resolvers never run at build time); those land in go_deps with their caps in go_dep_caps (import path → caps list),
since an @go target carries no CapsLegInfo of its own until its own glojure_library is generated. The miniature's Go
dep imports only the standard library, so its go_deps are empty.

The glojure runtime is consumed BY DIGEST: glojure_runtime is a sister_runtime (SisterRuntimeInfo, fetched by
sha256 through the `sister` extension); its sister/version/platform/digest go into the leg's artifact manifest, and
the runtime blob is an input of the leg action, so a different runtime is a different action.

Unit: :unit :ns default (§3.3 — for Go the package is the unit); :lib for cold vendored subtrees.
"""

load("@rules_go//go:def.bzl", "GoArchive", "go_binary", "go_library")
load("//caps:actions.bzl", "CAPS_TOOL_ATTRS", "proof_action", "tags_action")
load("//caps:providers.bzl", "CapsLegInfo")
load("//sister:providers.bzl", "SisterRuntimeInfo")

def _gen_label(label):
    return "//%s:%s" % (label.package, label.name)

def _glojure_leg_impl(ctx):
    name = ctx.label.name
    label_text = _gen_label(ctx.label)
    rt = ctx.attr.glojure_runtime[SisterRuntimeInfo]
    inferred = ctx.actions.declare_file("%s.caps.edn" % name)

    dep_caps = []
    for d in ctx.attr.deps:
        info = d[CapsLegInfo]
        dep_caps.append((info.importpath, info.inferred))
    extra = []
    for path, caps in ctx.attr.go_dep_caps.items():
        f = ctx.actions.declare_file("%s.godep/%s.caps.edn" % (name, path.replace("/", "_")))
        ctx.actions.write(f, "{:caps {:glojure #{%s}}}\n" % " ".join(['"%s"' % c for c in sorted(caps)]))
        extra.append((path, f))
    tags_action(ctx, label_text, ctx.files.srcs, dep_caps + extra, inferred, ctx.attr.fail_on_findings)

    proof = None
    module = None
    if ctx.attr.module:
        module = ctx.file.module
        proof = ctx.actions.declare_file("%s.proof.edn" % name)
        proof_action(ctx, label_text, "glojure", module, inferred, "inferred", proof)

    native = None
    if ctx.attr.go_lib and GoArchive in ctx.attr.go_lib:
        native = getattr(ctx.attr.go_lib[GoArchive].data, "export_file", None)

    manifest = ctx.actions.declare_file("%s.legjar/META-INF/vs/artifact.edn" % name)
    ctx.actions.write(manifest, (
        "{:label \"%s\" :leg :glojure :unit :%s :importpath \"%s\"\n" +
        " :sister {:runtime \"%s\" :version \"%s\" :platform \"%s\" :digest \"%s\"}\n" +
        " :native-record %s :module %s}\n"
    ) % (
        label_text,
        ctx.attr.unit,
        ctx.attr.importpath,
        rt.sister,
        rt.version,
        rt.platform,
        rt.digest,
        ("\"%s\"" % native.short_path) if native else "nil",
        ("\"%s\"" % module.short_path) if module else "nil",
    ))
    own = [inferred, manifest] + ([proof] if proof else []) + ([native] if native else [])
    return [
        DefaultInfo(files = depset(own)),
        CapsLegInfo(
            label = label_text,
            leg = "glojure",
            importpath = ctx.attr.importpath,
            inferred = inferred,
            declared = None,
            proof = proof,
            module = module,
            native_record = native,
        ),
        OutputGroupInfo(
            caps = depset([inferred] + ([proof] if proof else [])),
            native_records = depset([native] if native else []),
            modules = depset([module] if module else []),
        ),
    ]

_glojure_leg = rule(
    implementation = _glojure_leg_impl,
    attrs = dict({
        "importpath": attr.string(),
        "srcs": attr.label_list(allow_files = [".go"]),
        "deps": attr.label_list(providers = [CapsLegInfo]),
        "go_dep_caps": attr.string_list_dict(),
        "go_lib": attr.label(),
        "module": attr.label(allow_single_file = True),
        "glojure_runtime": attr.label(mandatory = True, providers = [SisterRuntimeInfo], cfg = "exec"),
        "unit": attr.string(default = "ns", values = ["ns", "record", "lib"]),
        "fail_on_findings": attr.bool(default = True),
    }, **CAPS_TOOL_ATTRS),
)

# Label(): resolved in rules_vs's repo mapping (MODULE.bazel use_repo), not the caller's.
_RT = Label("@sister_glojure//:runtime")

def _go_dep(d):
    return d + "_go" if d.startswith(":") or d.startswith("//") or d.startswith("@") else ":" + d + "_go"

def glojure_library(
        name,
        importpath,
        srcs,
        deps = [],
        go_deps = [],
        go_dep_caps = {},
        glj_srcs = [],
        glojure_runtime = _RT,
        unit = "ns",
        fail_on_findings = True,
        visibility = None,
        **kwargs):
    go_library(
        name = name + "_go",
        importpath = importpath,
        srcs = srcs,
        embedsrcs = glj_srcs,
        deps = [_go_dep(d) for d in deps] + go_deps,
        visibility = visibility,
        **kwargs
    )
    _glojure_leg(
        name = name,
        importpath = importpath,
        srcs = srcs,
        deps = deps,
        go_dep_caps = go_dep_caps,
        go_lib = ":" + name + "_go",
        glojure_runtime = glojure_runtime,
        unit = unit,
        fail_on_findings = fail_on_findings,
        visibility = visibility,
    )

def glojure_program(
        name,
        srcs,
        deps = [],
        go_deps = [],
        go_dep_caps = {},
        glojure_runtime = _RT,
        unit = "ns",
        fail_on_findings = True,
        visibility = None,
        **kwargs):
    go_binary(
        name = name + "_wasm",
        srcs = srcs,
        deps = [_go_dep(d) for d in deps] + go_deps,
        goos = "wasip1",
        goarch = "wasm",
        pure = "on",
        visibility = visibility,
        **kwargs
    )
    _glojure_leg(
        name = name,
        importpath = "",
        srcs = srcs,
        deps = deps,
        go_dep_caps = go_dep_caps,
        module = ":" + name + "_wasm",
        glojure_runtime = glojure_runtime,
        unit = unit,
        fail_on_findings = fail_on_findings,
        visibility = visibility,
    )
