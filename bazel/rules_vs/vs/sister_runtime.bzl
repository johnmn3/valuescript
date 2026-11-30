"""sister_runtime — a prebuilt sister runtime fetched by digest (IMPL-PLAN §3.5).

This is the rules_vs rule (not the W3-D naming stub under lanes/sister-runtimes,
which still fail()s and must not be bazel'd). The artifact is not in git: the
venue (or a local LPY_PREFIX) supplies python.wasm plus its WASI prefix, and
this rule checks the sha256 before dependents may use it.

Do not run Bazel on the box; the venue executes this.

Canonical wasm_cpython digest (W3-D-2 on J, folded from 6d298591c7):
9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7 (size 29338256).
The box rehearsal 739110bc… is not this pin. See docs/bazel-lanes/w4-basilisp/wasm-cpython-pin.edn.
"""

load(":providers.bzl", "SisterRuntimeInfo")

def _sister_runtime_impl(ctx):
    artifact = ctx.file.artifact
    if not artifact:
        fail("sister_runtime %s: artifact is required (the runtime blob, e.g. python.wasm)" % ctx.label)
    digest = ctx.attr.digest
    if not digest:
        fail("sister_runtime %s: digest is required (sha256 of the runtime blob). A missing digest is not a pin." % ctx.label)

    # The digest check itself runs as an action on the venue so a mismatched
    # blob cannot silently feed basilisp_library. The checker is a tiny
    # shell snippet via ctx.actions.run_shell — allowed here because Bazel
    # itself does not run on the box, and no VS guest can sha256 an undeclared
    # host file during analysis.
    stamp = ctx.actions.declare_file("%s.runtime.ok" % ctx.label.name)
    ctx.actions.run_shell(
        inputs = [artifact],
        outputs = [stamp],
        command = """set -eu
GOT=$(sha256sum "$1" | awk '{print $1}')
if [ "$GOT" != "$2" ]; then
  echo "sister_runtime digest mismatch: got $GOT want $2 ($1)" >&2
  exit 1
fi
echo "$GOT" > "$3"
""",
        arguments = [artifact.path, digest, stamp.path],
        mnemonic = "SisterRuntimeDigest",
        progress_message = "Check sister_runtime digest %{label}",
    )

    prefix_files = ctx.files.prefix
    return [
        DefaultInfo(files = depset([artifact, stamp] + prefix_files)),
        SisterRuntimeInfo(
            sister = ctx.attr.sister,
            version = ctx.attr.version,
            platform = ctx.attr.platform,
            digest = digest,
            artifact = artifact,
            prefix = depset(prefix_files),
        ),
    ]

sister_runtime = rule(
    implementation = _sister_runtime_impl,
    doc = "A prebuilt sister runtime fetched by digest from the §3.3 CAS (or a local prefix on the venue).",
    attrs = {
        "sister": attr.string(mandatory = True, doc = "runtime name, e.g. wasm_cpython"),
        "version": attr.string(mandatory = True),
        "platform": attr.string(mandatory = True),
        "digest": attr.string(mandatory = True, doc = "sha256 of artifact"),
        "artifact": attr.label(allow_single_file = True, mandatory = True, doc = "the runtime blob"),
        "prefix": attr.label_list(allow_files = True, doc = "WASI prefix tree files the runtime needs at run time"),
    },
)
