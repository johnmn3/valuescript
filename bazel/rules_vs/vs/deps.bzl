"""@deps — the tools.deps bridge (IMPL-PLAN §3.5 resolver bridges; the rules_clojure / Griffin shape: @deps generated
from a tools.deps resolution, java_import targets, rules_jvm_external naming).

Resolution NEVER runs here. It ran at LOCK time (tools.deps over deps.edn -> basis), and rules_vs/tools/deps_render.vs
rendered three checked-in files from it: maven.lock.edn (§3.2 :resolved :maven pins), deps_lock.json (the same pins
for json.decode here) and deps.BUILD.bazel (the hub's BUILD, written verbatim below — one renderer, in VS).
At fetch, this extension declares one http_jar per pinned artifact; a sha256 mismatch is a FETCH failure (§3.5).

Consumer:   deps = use_extension("@rules_vs//vs:deps.bzl", "deps")
            deps.lock(json = "//build/deps:deps_lock.json", build = "//build/deps:deps.BUILD.bazel")
            use_repo(deps, "deps")
Targets:    @deps//:org_clojure_data_json  (java_import; its resolved deps as deps)
"""

load("@bazel_tools//tools/build_defs/repo:http.bzl", "http_jar")

def _hub_impl(rctx):
    rctx.file("BUILD.bazel", rctx.attr.build_content)
    rctx.file("REPO.bazel", "")

_hub = repository_rule(implementation = _hub_impl, attrs = {"build_content": attr.string(mandatory = True)})

_lock = tag_class(attrs = {
    "json": attr.label(mandatory = True, allow_single_file = True),
    "build": attr.label(mandatory = True, allow_single_file = True),
})

def _deps_impl(mctx):
    locks = [t for m in mctx.modules for t in m.tags.lock]
    if len(locks) != 1:
        fail("rules_vs @deps: exactly one deps.lock(...) is required, got %d" % len(locks))
    lock = locks[0]
    data = json.decode(mctx.read(lock.json))
    if data.get("version") != 1:
        fail("rules_vs @deps: deps_lock.json version %s, want 1" % data.get("version"))
    for name, a in data["artifacts"].items():
        http_jar(name = "deps_" + name, urls = [a["url"]], sha256 = a["sha256"])
    _hub(name = "deps", build_content = mctx.read(lock.build))
    return mctx.extension_metadata(reproducible = True)

deps = module_extension(implementation = _deps_impl, tag_classes = {"lock": _lock})
