"""sister_runtime — Starlark stub that names the W3-D runtimes by digest.

Local scaffolding. Not generated from bazel.vs.edn, not part of rules_vs
yet. Do not `bazel` this file on this box (the rule fails on purpose).
Digests below are box-rehearsal CAS stand-in blobs unless noted. Endive
also has a venue digest from J; that blob is not on this box.

§3.5 also lists a jank runtime. The W3-D brief's step zero does not.
This stub follows the brief and omits jank.

Action/cache keys for a later rules_vs implementation must come from
vs.toolchain.build-keys (§3.3), not from the stand-in ac/ files here.
"""

# Pins and rehearsal digests measured 2026-11-29. See
# lanes/sister-runtimes/REPORT.md and cas-standin/BLOBS.md.
SISTER_RUNTIMES = {
    "endive": {
        "repo": "johnmn3/valuescript",
        "ref": "spike/chicory-selfhost",
        "sha": "c73d7fe773d1354953ec681ee9e0d90331bcfbc7",
        "build_entry": "cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build",
        "artifact": "vs-interp",
        "version": "spike/chicory-selfhost",
        "platform": "linux-amd64 (cc)",
        # box rehearsal, on disk at cas-standin/cas/<digest>
        "artifact_digest": "fa70c33ea714e51f0d2daacfed90047a00ba1b25ba8a9dc1ffa12d63dd573f56",
        "artifact_size": 178720,
        # venue J, 2026-11-29 12:42 PM ET; blob not on this box
        "venue_digest": "1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943",
        "venue_size": 194576,
        "smoke_command": "vs-interp",
        "smoke_expect": "usage: vs-interp",
        "smoke_exit": 64,
    },
    "wasm_cpython": {
        "repo": "johnmn3/valuescript",
        "ref": "claude/zealous-lamport-t99phl (specs/sister/lpy/rebuild.sh)",
        "sha": "9f2bdd2a267590bb09e562c0b310baa91ca47ce8",
        "build_entry": "bash specs/sister/lpy/rebuild.sh <root>",
        "artifact": "cross-build/wasm32-wasip1/python.wasm",
        "version": "3.13.18",
        "platform": "wasm32-wasip1",
        "artifact_digest": "739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00",
        "artifact_size": 29336504,
        "sources_quoted_digest": "d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868",
        "sources_sha_match": False,
        "venue_digest": "9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7",
        "venue_size": 29338256,
        "smoke_command": "wasmtime run --wasm max-wasm-stack=8388608 --wasi preview2 --argv0 cross-build/wasm32-wasip1/python.wasm --dir <Python-3.13.18 prefix>::/ --env PYTHONDONTWRITEBYTECODE=1 <python.wasm> -c 'import sys; print(sys.version)'",
        "smoke_expect": "3.13.18",
        "smoke_exit": 0,
        "smoke_note": "the wasm blob alone is not enough; the WASI prefix/stdlib from the same rebuild.sh output must be mounted",
    },
    "glojure": {
        # Plan §3.3 / W4-C favor upstream glojure over eve's glj-eve consumer.
        "repo": "glojurelang/glojure",
        "ref": "v0.7.22",
        "sha": "28890e905f38cb8f136e681b920b09abbc5ba1f2",
        "build_entry": "CGO_ENABLED=0 go build -trimpath -ldflags=-buildid= -o glj ./cmd/glj",
        "artifact": "glj",
        "version": "0.7.22",
        "platform": "linux-amd64 (go)",
        "artifact_digest": "223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067",
        "artifact_size": 28580370,
        "reproducible": True,
        "historical_rehearsal_digest": "12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06",
        # venue J, original filed script, Go 1.27.4; full digest from W3-D-5
        "venue_digest": "ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89",
        "venue_size": 30092686,
        "venue_digest_complete": True,
        "smoke_command": "./glj --version",
        "smoke_expect": "glojure v0.7.22",
        "smoke_exit": 0,
    },
    "teavm": {
        "repo": "johnmn3/atom.broker",
        "ref": "lane-m/teavm-c1-j6",
        "sha": "8023e82aecacd98294399a468c15c6644a58dce9",
        "build_entry": "bash multi-bodied/teavm/fetch-fork-upstream.sh && bash multi-bodied/teavm/test/fork-hello.sh",
        "artifact": "multi-bodied/teavm/fork/core/build/libs/core-0.14.1-c1.jar",
        "version": "0.14.1-c1",
        "platform": "wasm-gc",
        "artifact_digest": "1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63",
        "venue_digest": "1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63",
        "venue_size": 3006675,
        "venue_byte_identical_to_rehearsal": True,
        "artifact_size": 3006675,
        "related_digests": {
            "classlib-0.14.1-c1.jar": "b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62",
            "tools/core/core-0.14.1-c1.jar": "b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e",
        },
        "smoke_command": "bash multi-bodied/teavm/test/fork-hello.sh",
        "smoke_expect": "c1-fork-ok",
        "smoke_exit": 0,
        "do_not_open": "CLAUDE.md",
    },
}

def _sister_runtime_impl(ctx):
    # Names pins, digests, and smoke commands only. Does not fetch or build.
    fail("sister_runtime is a naming stub; do not run Bazel on this box")

sister_runtime = rule(
    implementation = _sister_runtime_impl,
    attrs = {
        "sister": attr.string(mandatory = True, values = sorted(SISTER_RUNTIMES.keys())),
        "version": attr.string(),
        "platform": attr.string(),
        "digest": attr.string(doc = "sha256 of the built runtime blob in cas/<sha256>."),
        "smoke_command": attr.string(doc = "Command that smokes a fetched blob (or the sister's own script)."),
    },
    doc = "A prebuilt sister runtime named by digest from the §3.3 CAS stand-in. Stub only; do not bazel.",
)
