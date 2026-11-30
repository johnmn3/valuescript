"""CapsLegInfo — one sister leg's capability facts (IMPL-PLAN §3.6, §3.2 lockfile :caps; W4-D consumes it)."""

CapsLegInfo = provider(
    doc = "A built sister leg's caps: Layer-1 inferred (Go) or declared (jank), and the Layer-2 proof.",
    fields = {
        "label": "string: the generator-form label //pkg:name",
        "leg": "string: glojure | jank",
        "importpath": "string: Go import path (glojure leg), '' otherwise",
        "inferred": "File or None: <name>.caps.edn from the Go tagger; None for jank (no tagger exists for the leg)",
        "declared": "File or None: <name>.declared.edn for jank (bazel.vs.edn :caps); None for Go",
        "proof": "File or None: <name>.proof.edn — proven set + drift result (None for a library with no module)",
        "module": "File or None: the built wasm module the proof read",
        "native_record": "File or None: §3.3 native record (Go: export data; jank: the wasm module)",
    },
)
