"""sister_runtime — Starlark stub that names the W3-D runtimes.

Local scaffolding only (2026-11-28). Not generated from bazel.vs.edn,
not part of rules_vs yet (that repo does not exist; IMPL-PLAN §3.5
places the real rule there). Do not `bazel` this file on hatch or
this box. Digests stay unset until a venue build measures them.

A sister_runtime target is a prebuilt runtime, configured by
{:version :platform}, distributed through the §3.3 CAS. A session
downloads its sisters; "sister available in this thread" becomes a
lockfile fact (IMPL-PLAN §3.5).

§3.5 also lists a jank runtime. The W3-D brief's step zero does not.
This stub follows the brief and omits jank.

The §5 Wave 3 row adds the TeaVM runtime "when W0-C's tree is in
hand." Step zero located that tree (atom.broker lane-m/teavm-c1-j6
@ 8023e82aecacd98294399a468c15c6644a58dce9), so TeaVM is named.
"""

# Pins re-derived 2026-11-28 on the box (see lanes/sister-runtimes/REPORT.md).
# artifact_digest is the built runtime, not the source tarball, and is
# unset until measured on the venue.
SISTER_RUNTIMES = {
    "endive": {
        "repo": "johnmn3/valuescript",
        "ref": "spike/chicory-selfhost",
        "sha": "c73d7fe773d1354953ec681ee9e0d90331bcfbc7",
        "build_entry": "cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build",
        "artifact": "vs-interp",
        "version": "unmeasured",
        "platform": "unmeasured",
        "artifact_digest": None,  # UNVERIFIED — not built on the venue
    },
    "wasm_cpython": {
        "repo": "python.org (source pin in johnmn3/valuescript specs/sister/lpy/SOURCES @ db4f8f98266c59265d7457b0a956b46f9ab2db7c)",
        "ref": "CPython-3.13.18 + wasi-sdk-24",
        "sha": "source tarball sha256 99dbc847fb6a3fb26358370fb4c591215864116ebb584f2b89ab0b74c51dfa2a (re-derived)",
        "build_entry": "specs/sister/lpy/rebuild.sh <root>",
        "artifact": "cross-build/wasm32-wasip1/python.wasm",
        "version": "3.13.18",
        "platform": "wasm32-wasip1",
        "artifact_digest": None,  # SOURCES quotes d87211f0… — UNVERIFIED on the venue
    },
    "glojure": {
        # Plan §3.3 native record is "Glojure/Go | package | export-data bytes";
        # W4-C is glojure_library via rules_go. That favors upstream glojure
        # over eve's glj-eve binary. Still a brief-level ambiguity: see REPORT.md.
        "repo": "glojurelang/glojure",
        "ref": "v0.7.22",
        "sha": "28890e905f38cb8f136e681b920b09abbc5ba1f2",
        "build_entry": "upstream tag; eve consumes it via SeniorCareMarket/eve main @ 6f529535bb5504ea90a11b386c4e4856b3d26dd3 impls/glojure/build.sh",
        "artifact": "unmeasured (upstream glojure vs eveglj/glj-eve — UNVERIFIED)",
        "version": "0.7.22",
        "platform": "unmeasured",
        "artifact_digest": None,
    },
    "teavm": {
        "repo": "johnmn3/atom.broker",
        "ref": "lane-m/teavm-c1-j6",
        "sha": "8023e82aecacd98294399a468c15c6644a58dce9",
        "build_entry": "multi-bodied/teavm/build.sh <work-dir> <main-ns> <out-dir> <source-root>...",
        "artifact": "unmeasured",
        "version": "0.14.1-c1",  # quoted from SCOPE.md at c73d7fe7 (fork/gradle.properties) — UNVERIFIED as a built artifact
        "platform": "wasmgc",
        "artifact_digest": None,
    },
}

def _sister_runtime_impl(ctx):
    # Intentionally empty: this stub names pins; it does not fetch or build.
    # A later rules_vs implementation should: declare {:version, :platform}
    # configurations, put/get the artifact by digest from the §3.3 CAS, and
    # fail the fetch if the digest is missing or mismatches.
    fail("sister_runtime is a naming stub; do not run Bazel on this box")

sister_runtime = rule(
    implementation = _sister_runtime_impl,
    attrs = {
        "sister": attr.string(mandatory = True, values = sorted(SISTER_RUNTIMES.keys())),
        "version": attr.string(),
        "platform": attr.string(),
        "digest": attr.string(doc = "sha256 of the built runtime blob in cas/<sha256>. Empty until measured."),
    },
    doc = "A prebuilt sister runtime fetched by digest from the §3.3 CAS. Stub only.",
)
