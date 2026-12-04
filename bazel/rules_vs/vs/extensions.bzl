"""@vs — the pinned valuescript tree whose launcher (bin/vs) runs the vs_library worker.

Consumer:   vs = use_extension("@rules_vs//vs:extensions.bzl", "vs")
            vs.tree(path = "../../../..")   # monorepo: relative to the consuming workspace root
            vs.tree()                       # or: --repo_env=VS_TREE=<absolute checkout path>
rules_vs's own MODULE.bazel use_repo()s "vs", so its rules' Label("@vs//...") defaults resolve.

MONOREPO (John, 2026-11-29 07:22 ET): rules_vs lives at bazel/rules_vs/ inside johnmn3/valuescript, so the VS tree
is normally the checkout rules_vs itself sits in; a relative path is resolved against the root of the Bazel
workspace being built (rctx.workspace_root). PREP NOTE: a local checkout, not a fetched archive — the tree is
~115k files; the tier-2/3 CAS (Wave 5) is where a pinned, digest-checked VS toolchain artifact replaces this.

@vs//:tree_sha.txt carries `git rev-parse HEAD` of the tree (or "unpinned"); the worker stamps it into the §3.7
artifact manifest's :sister :version.
"""

_BUILD = '''
package(default_visibility = ["//visibility:public"])

exports_files([
    "tree/bin/vs",
    "tree_sha.txt",
    # W4-A: TeaVM tagger table
    "tree/src/vs/toolchain/build_tags_java.edn",
    # W4-C: the capability-leg tools the glojure_library / jank_library actions run, and the Go tagger table
    "tree/toolchain/build-tags-go.vs",
    "tree/toolchain/build-proof-leg.vs",
    "tree/src/vs/toolchain/build_tags_go.edn",
])

# The native engine's sources (bazel/rules_vs/engine: one cc_binary per aot/build.c output, plus src/term/hosts/c's
# vs-embed). Exported file by file so //engine names each source; the aot directory's headers and its #include'd .c
# files are one header set there.
exports_files(glob([
    "tree/spike/chicory-selfhost/aot/*.c",
    "tree/spike/chicory-selfhost/aot/*.h",
    "tree/spike/chicory-selfhost/aot/vs-interp.sigs",
    "tree/spike/chicory-selfhost/aot/test/*.c",
    "tree/spike/chicory-selfhost/aot/test/embed/*.c",
    "tree/spike/chicory-selfhost/emit-c/spike/modc/*.java",
    "tree/spike/chicory-selfhost/endive-patches/wasm/src/main/java/run/endive/wasm/Encoding.java",
    "tree/term/hosts/c/*.c",
    # lane R8's cc-wasm and cc-wasm-boot (//engine:cc-wasm, //engine:cc-wasm-boot)
    "tree/toolchain/cc-wasm/*.c",
    "tree/toolchain/cc-wasm/*.h",
]))

# What the launcher reads: bin/vs -> scripts/vs-wasm-leg -> the pair under src/vs/kernel/wasm, the C embedder,
# the sources a worker program requires (vs.toolchain.build-keys from src/). records/ is excluded (the VS leg's
# records come from the session); bazel/ is excluded (rules_vs itself, and nested workspaces' bazel-* symlinks).
filegroup(
    name = "vs_tree",
    srcs = glob(
        ["tree/bin/**", "tree/scripts/**", "tree/src/**", "tree/vendor/**", "tree/term/hosts/c/**", "tree/toolchain/**"],
        exclude = ["tree/**/.work/**", "tree/**/bazel-*/**"],
    ),
)
'''

def _resolve(rctx, path):
    if path.startswith("/"):
        return path
    return "%s/%s" % (rctx.workspace_root, path)

def _vs_tree_repo_impl(rctx):
    path = _resolve(rctx, rctx.attr.path)
    if not rctx.path(path + "/bin/vs").exists:
        fail("rules_vs: %s is not a valuescript checkout (no bin/vs)" % path)
    rctx.symlink(path, "tree")
    res = rctx.execute(["git", "-C", path, "rev-parse", "HEAD"])
    sha = res.stdout.strip() if res.return_code == 0 else ""
    rctx.file("tree_sha.txt", (sha or "unpinned") + "\n")
    rctx.file("BUILD.bazel", _BUILD)
    rctx.file("REPO.bazel", "")

_vs_tree_repo = repository_rule(
    implementation = _vs_tree_repo_impl,
    attrs = {"path": attr.string(mandatory = True)},
    local = True,
)

_tree = tag_class(attrs = {"path": attr.string(doc = "checkout path (absolute, or relative to the workspace root); empty = --repo_env=VS_TREE")})

def _vs_impl(mctx):
    # --repo_env=VS_TREE stands on its own: with no vs.tree tag the tag list is empty, and VS_TREE is still the tree
    # (JOB ER-NE-2, frodo: a root module with no vs.tree tag failed analysis here before).
    env = mctx.getenv("VS_TREE", "")
    tags = [t.path for m in mctx.modules for t in m.tags.tree]
    paths = [env] if env else tags
    if len(paths) != 1 or not paths[0]:
        fail("rules_vs: exactly one vs.tree(path=...) (or --repo_env=VS_TREE=...) is required, got %s" % paths)
    _vs_tree_repo(name = "vs", path = paths[0])

vs = module_extension(implementation = _vs_impl, tag_classes = {"tree": _tree}, environ = ["VS_TREE"])
