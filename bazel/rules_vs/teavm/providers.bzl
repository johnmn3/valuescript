"""Providers for the TeaVM leg (IMPL-PLAN §3.5 sister_runtime, §3.6 shim index, §3.7 jar contents). W4-A."""

TeavmRuntimeInfo = provider(
    doc = "The TeaVM sister runtime: the fork's per-module jars (NOT the CLI shadow jar: its merged TeaVMPlugin " +
          "service file keeps only JCLPlugin — measured on the sister line). Built once by the sister_runtime " +
          "target (W3-D), consumed here; teavm_library never builds a private copy.",
    fields = {
        "classpath": "depset of File: the fork's module jars + the CLI classes + commons-cli",
        "version": "string: the fork version, e.g. 0.14.1-c1",
        "pin": "string: repo@sha the runtime was built from (atom.broker lane-m/teavm-c1-j6-transferto @ 0068983c…)",
    },
)

TeavmInfo = provider(
    doc = "One teavm_library target's TeaVM-leg outputs.",
    fields = {
        "label": "string: //pkg:name",
        "unit": "string: ns | record | lib (default ns; lib for cold vendored subtrees)",
        "wasm": "File: the wasm-gc module",
        "shim_index": "File: <name>.teavm.shim.edn — the crossing surface, attributed to JDK API (ships in the jar)",
        "caps": "File: <name>.teavm.caps.edn — the Layer-1 inferred :caps {:teavm #{…}} + findings",
        "tier3": "bool: may this leg's outputs write tier 3? False until build-twice is proven (§7)",
    },
)
