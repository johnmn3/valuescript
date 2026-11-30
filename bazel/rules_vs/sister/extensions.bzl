"""`sister` module extension — fetch sister runtimes by digest (IMPL-PLAN §3.3 CAS layout, §3.5 sister_runtime).

Consumer (MODULE.bazel):
    sister = use_extension("@rules_vs//sister:extensions.bzl", "sister")
    sister.runtime(name = "sister_glojure", sister = "glojure", version = "0.7.22", platform = "linux-amd64",
                   sha256 = "<64 hex>", entry = "glj")
    use_repo(sister, "sister_glojure")
Then @sister_glojure//:runtime is a sister_runtime target (SisterRuntimeInfo).

Resolution order for the blob: file://$VS_CAS_ROOT/cas/<sha256> (the tier-2 CAS; --repo_env=VS_CAS_ROOT=<dir>),
then each of `urls`. `archive = True` extracts (strip_prefix) and `entry` names the driver inside; otherwise the
blob itself is the entry (made executable). Bazel verifies sha256 on every route.
"""

_BUILD = '''
load("@rules_vs//sister:defs.bzl", "sister_runtime")

package(default_visibility = ["//visibility:public"])

sister_runtime(
    name = "runtime",
    sister = "{sister}",
    version = "{version}",
    platform = "{platform}",
    digest = "{sha256}",
    entry = "{entry}",
    files = glob(["**"], exclude = ["BUILD.bazel", "REPO.bazel", "WORKSPACE*"]),
)

exports_files(glob(["**"], exclude = ["BUILD.bazel", "REPO.bazel"]))
'''

def _urls(rctx):
    out = []
    cas = rctx.getenv("VS_CAS_ROOT", "")
    if cas:
        out.append("file://%s/cas/%s" % (cas, rctx.attr.sha256))
    out.extend(rctx.attr.urls)
    if not out:
        fail("sister %s: no route to blob %s — set --repo_env=VS_CAS_ROOT (tier-2 CAS holding cas/<sha256>) or give urls" %
             (rctx.attr.sister, rctx.attr.sha256))
    return out

# A .deb is an ar archive of debian-binary, control.tar.* and data.tar.*. download_and_extract(type = "deb") unpacks
# ONLY the ar layer (W4C-E2 venue receipt, J 9:34 PM ET, Bazel 9.3.3 and 8.9.0 alike: the sister_jank repo held
# debian-binary, control.tar.zst and data.tar.zst, and usr/local/bin/jank was missing). The package's file tree is
# data.tar.*, so it is extracted in a second step, strip_prefix applying to it, and the ar members are removed.
DEB_DATA_MEMBERS = ["data.tar.zst", "data.tar.xz", "data.tar.gz", "data.tar.bz2", "data.tar"]
DEB_CONTROL_MEMBERS = ["debian-binary", "control.tar.zst", "control.tar.xz", "control.tar.gz", "control.tar"]

def _extract_deb_data(rctx):
    data = [m for m in DEB_DATA_MEMBERS if rctx.path(m).exists]
    if not data:
        fail("sister %s: deb %s has no data.tar.* member (members: ar layer only)" % (rctx.attr.sister, rctx.attr.sha256))
    rctx.extract(archive = data[0], strip_prefix = rctx.attr.strip_prefix)
    for m in DEB_CONTROL_MEMBERS + data:
        if rctx.path(m).exists:
            rctx.delete(m)

def _sister_blob_repo_impl(rctx):
    if rctx.attr.archive:
        deb = rctx.attr.type == "deb"
        rctx.download_and_extract(
            url = _urls(rctx),
            sha256 = rctx.attr.sha256,
            type = rctx.attr.type,
            strip_prefix = "" if deb else rctx.attr.strip_prefix,
        )
        if deb:
            _extract_deb_data(rctx)
        if not rctx.path(rctx.attr.entry).exists:
            fail("sister %s: entry %s is not in the fetched tree of %s" % (rctx.attr.sister, rctx.attr.entry, rctx.attr.sha256))
    else:
        rctx.download(url = _urls(rctx), output = rctx.attr.entry, sha256 = rctx.attr.sha256, executable = True)
    rctx.file("BUILD.bazel", _BUILD.format(
        sister = rctx.attr.sister,
        version = rctx.attr.version,
        platform = rctx.attr.platform,
        sha256 = rctx.attr.sha256,
        entry = rctx.attr.entry,
    ))
    rctx.file("REPO.bazel", "")

_sister_blob_repo = repository_rule(
    implementation = _sister_blob_repo_impl,
    attrs = {
        "sister": attr.string(mandatory = True),
        "version": attr.string(mandatory = True),
        "platform": attr.string(mandatory = True),
        "sha256": attr.string(mandatory = True),
        "urls": attr.string_list(),
        "archive": attr.bool(default = False),
        "type": attr.string(default = ""),
        "strip_prefix": attr.string(default = ""),
        "entry": attr.string(mandatory = True),
    },
    environ = ["VS_CAS_ROOT"],
)

_runtime = tag_class(attrs = {
    "name": attr.string(mandatory = True),
    "sister": attr.string(mandatory = True),
    "version": attr.string(mandatory = True),
    "platform": attr.string(mandatory = True),
    "sha256": attr.string(mandatory = True),
    "urls": attr.string_list(),
    "archive": attr.bool(default = False),
    "type": attr.string(default = ""),
    "strip_prefix": attr.string(default = ""),
    "entry": attr.string(mandatory = True),
})

def _sister_impl(mctx):
    seen = {}
    for m in mctx.modules:
        for t in m.tags.runtime:
            if t.name in seen:
                if seen[t.name] != t.sha256:
                    fail("sister %s pinned twice with different digests: %s vs %s" % (t.name, seen[t.name], t.sha256))
                continue
            seen[t.name] = t.sha256
            _sister_blob_repo(
                name = t.name,
                sister = t.sister,
                version = t.version,
                platform = t.platform,
                sha256 = t.sha256,
                urls = t.urls,
                archive = t.archive,
                type = t.type,
                strip_prefix = t.strip_prefix,
                entry = t.entry,
            )

sister = module_extension(implementation = _sister_impl, tag_classes = {"runtime": _runtime}, environ = ["VS_CAS_ROOT"])
