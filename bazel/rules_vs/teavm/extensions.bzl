"""@teavm_runtime — the venue's staging of the W3-D sister_runtime TeaVM artifact (the fork's module jars).

Consumer:   teavm = use_extension("@rules_vs//teavm:extensions.bzl", "teavm")
            teavm.runtime(path = "<dir of jars>")   # or --repo_env=TEAVM_RUNTIME_DIR=<dir>
            use_repo(teavm, "teavm_runtime")
The directory holds the jars fork-classpath.sh names (+ the CLI classes as cli-classes.jar, + commons-cli-1.10.0.jar).
A jar whose sha256 is pinned below and does not match is a FETCH FAILURE (§3.5: pin/digest mismatch fails the fetch).
"""

# Built from atom.broker lane-m/teavm-c1-j6-transferto @ 0068983caef63043ecf2267944e05a2c00773754 (8023e82a + TReader.transferTo,
# W4-A 2026-11-29). core and tools/core are byte-identical to W3-D's rehearsal at 8023e82a; classlib changed
# (W3-D b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62 -> 93024ff1…, the TReader fix).
_PINNED = {
    "core-0.14.1-c1.jar": "1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63",
    "classlib-0.14.1-c1.jar": "93024ff1b39d474efaddaab127ed49a83fbd0d9d3daab28aafa6c443ffa1b0cc",
    "tools-core-0.14.1-c1.jar": "b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e",
}

def _teavm_runtime_repo_impl(rctx):
    path = rctx.attr.path or rctx.os.environ.get("TEAVM_RUNTIME_DIR", "")
    if not path:
        fail("teavm_runtime: no path (teavm.runtime(path=...) or --repo_env=TEAVM_RUNTIME_DIR)")
    src = rctx.path(path)
    for jar in src.readdir():
        if not jar.basename.endswith(".jar"):
            continue
        rctx.symlink(jar, "jars/" + jar.basename)
        want = _PINNED.get(jar.basename)
        if want:
            res = rctx.execute(["sha256sum", str(jar)])
            got = res.stdout.split(" ")[0]
            if got != want:
                fail("teavm_runtime: %s sha256 %s, pinned %s" % (jar.basename, got, want))
    rctx.file("BUILD.bazel", 'package(default_visibility = ["//visibility:public"])\n' +
                             'filegroup(name = "jars", srcs = glob(["jars/*.jar"]))\n')

teavm_runtime_repo = repository_rule(
    implementation = _teavm_runtime_repo_impl,
    attrs = {"path": attr.string()},
    environ = ["TEAVM_RUNTIME_DIR"],
)

def _teavm_impl(mctx):
    path = ""
    for mod in mctx.modules:
        for r in mod.tags.runtime:
            path = r.path
    teavm_runtime_repo(name = "teavm_runtime", path = path)

teavm = module_extension(
    implementation = _teavm_impl,
    tag_classes = {"runtime": tag_class(attrs = {"path": attr.string()})},
)
