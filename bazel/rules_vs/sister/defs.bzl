"""sister_runtime — a sister runtime as a build target, fetched by digest (IMPL-PLAN §3.5; W3-D's target, made real).

PROVENANCE (W4-C, 2026-11-29 ET): at the merged tip of claude/bazel-w4c-go-jank (claude/bazel-w3-sisters @1e0439b6a8)
the only sister_runtime was lanes/sister-runtimes/cas-standin/stubs/sister_runtime.bzl, whose implementation is
fail("sister_runtime is a naming stub; do not run Bazel on this box") with every artifact_digest None. W4-C's rules
consume the glojure runtime by digest, so the rule is made real here, in rules_vs where §3.5 places it. The stub and
its manifests are left untouched (W3-D's record); the pins below carry over its repo/ref/sha.

A sister_runtime target is created by the `sister` module extension (sister/extensions.bzl), whose repository rule
fetches the blob with Bazel's own digest check (repository_ctx.download / download_and_extract with sha256): a
missing or mismatched digest is a FETCH failure, never a build-time surprise. URLs are tried in order: first the
§3.3 tier-2 CAS layout `file://$VS_CAS_ROOT/cas/<sha256>` (when --repo_env=VS_CAS_ROOT is set), then any upstream
URLs the tag names. "Sister available in this thread" becomes a lockfile fact: the digest is the pin.
"""

load(":providers.bzl", "SisterRuntimeInfo")

def _sister_runtime_impl(ctx):
    entry = ctx.file.entry
    files = depset([entry] + ctx.files.files)
    return [
        DefaultInfo(files = depset([entry]), runfiles = ctx.runfiles(transitive_files = files)),
        SisterRuntimeInfo(
            sister = ctx.attr.sister,
            version = ctx.attr.version,
            platform = ctx.attr.platform,
            digest = ctx.attr.digest,
            entry = entry,
            files = files,
        ),
    ]

sister_runtime = rule(
    implementation = _sister_runtime_impl,
    doc = "A prebuilt sister runtime; instantiated inside the repo the `sister` extension fetched by digest.",
    attrs = {
        "sister": attr.string(mandatory = True),
        "version": attr.string(mandatory = True),
        "platform": attr.string(mandatory = True),
        "digest": attr.string(mandatory = True, doc = "sha256 the fetch verified"),
        "entry": attr.label(mandatory = True, allow_single_file = True, cfg = "exec"),
        "files": attr.label_list(allow_files = True, cfg = "exec"),
    },
    provides = [SisterRuntimeInfo],
)
