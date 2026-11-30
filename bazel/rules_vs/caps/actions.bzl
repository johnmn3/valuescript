"""Capability-leg actions shared by glojure_library and jank_library (IMPL-PLAN §3.6; W4-C).

Two actions, both a .vs tool run by the pinned tree's launcher (@vs//:tree/bin/vs `run <tool.vs> …`, the same route
vs_library's worker takes, minus the worker — these run once per target):
  _GlojureTags / tags_action   toolchain/build-tags-go.vs   Layer 1 (Go only): sources + table → <name>.caps.edn
  _LegProof    / proof_action  toolchain/build-proof-leg.vs Layer 2 + drift: module + comparison set → <name>.proof.edn
The comparison set is the tagger's inferred caps (Go) or the DECLARED caps (jank — no tagger exists for the leg).
Every file the wasm guest reads is a real-file copy under bazel-out (guest_copy): WASI refuses a symlink whose target
leaves the preopen (vs/defs.bzl _guest_copy, measured on J 2026-11-29). No env enters any key.
"""

_ENV = {"VS_ENGINE": "wasmtime"}

def guest_copy(ctx, f, prefix):
    """A real-file copy of f under bazel-out (WASI guest reads; see the module docstring).

    Args:
      ctx: the rule context.
      f: the input File.
      prefix: a subdirectory tag (tags, proof) so the two actions never collide.

    Returns:
      The copied File.
    """
    c = ctx.actions.declare_file("%s.%s/%s" % (ctx.label.name, prefix, f.short_path.replace("../", "external/")))
    ctx.actions.expand_template(template = f, output = c, substitutions = {})
    return c

def _run_tool(ctx, tool, args, inputs, outputs, mnemonic, msg):
    ctx.actions.run(
        executable = ctx.executable._vs,
        arguments = ["run", tool.path, args],
        inputs = depset(inputs + [tool]),
        tools = ctx.files._vs_tree,
        outputs = outputs,
        env = _ENV,
        use_default_shell_env = True,
        mnemonic = mnemonic,
        progress_message = msg,
        execution_requirements = {"no-sandbox": "1"},
    )

def caps_edn(caps):
    """Render a per-sister caps dict as the EDN the proof tool reads.

    Args:
      caps: {"jank": ["wasi:…", …]} — leg name → capability names.

    Returns:
      The text {:caps {:jank #{…}}} with legs and names sorted (deterministic).
    """
    legs = []
    for leg in sorted(caps.keys()):
        legs.append(":%s #{%s}" % (leg, " ".join(['"%s"' % c for c in sorted(caps[leg])])))
    return "{:caps {%s}}\n" % " ".join(legs)

def tags_action(ctx, label_text, srcs, dep_caps, out, fail_on_findings):
    """Register the Go Layer-1 tagger action (toolchain/build-tags-go.vs).

    Args:
      ctx: the rule context (carries CAPS_TOOL_ATTRS).
      label_text: the generator-form label //pkg:name.
      srcs: the target's .go Files.
      dep_caps: list of (import path, caps.edn File) for in-graph Go deps.
      out: the <name>.caps.edn output File.
      fail_on_findings: a tagger finding fails the action when True.
    """
    table = guest_copy(ctx, ctx.file._go_table, "tags")
    copies = [guest_copy(ctx, f, "tags") for f in srcs]
    dep_copies = [(p, guest_copy(ctx, f, "tags")) for (p, f) in dep_caps]
    args = ctx.actions.args()
    args.add("--label", label_text)
    args.add("--table", table)
    args.add("--out", out)
    for (p, f) in dep_copies:
        args.add_all(["--dep", p, f])
    if fail_on_findings:
        args.add("--fail-on-findings")
    args.add_all(copies)
    _run_tool(
        ctx,
        ctx.file._tags_tool,
        args,
        [table] + copies + [f for (_, f) in dep_copies],
        [out],
        "GlojureTags",
        "Go Layer-1 tags %{label}",
    )

def proof_action(ctx, label_text, leg, module, against, kind, out):
    """Register the Layer-2 proof + drift action (toolchain/build-proof-leg.vs).

    Args:
      ctx: the rule context (carries CAPS_TOOL_ATTRS).
      label_text: the generator-form label //pkg:name.
      leg: "glojure" or "jank".
      module: the built wasm module File.
      against: the comparison caps.edn File (inferred for Go, declared for jank).
      kind: "inferred" or "declared".
      out: the <name>.proof.edn output File.
    """
    m = guest_copy(ctx, module, "proof")
    a = guest_copy(ctx, against, "proof")
    args = ctx.actions.args()
    args.add_all(["--label", label_text, "--leg", leg, "--module", m, "--against", a, "--kind", kind, "--out", out])
    _run_tool(ctx, ctx.file._proof_tool, args, [m, a], [out], "LegProof", "Layer-2 proof (" + leg + ") %{label}")

# The private attrs every capability-leg rule carries.
CAPS_TOOL_ATTRS = {
    "_vs": attr.label(default = Label("@vs//:tree/bin/vs"), allow_single_file = True, executable = True, cfg = "exec"),
    "_vs_tree": attr.label(default = Label("@vs//:vs_tree"), cfg = "exec"),
    "_tags_tool": attr.label(default = Label("@vs//:tree/toolchain/build-tags-go.vs"), allow_single_file = True),
    "_proof_tool": attr.label(default = Label("@vs//:tree/toolchain/build-proof-leg.vs"), allow_single_file = True),
    "_go_table": attr.label(default = Label("@vs//:tree/src/vs/toolchain/build_tags_go.edn"), allow_single_file = True),
}
