"""VsInfo — what a vs_library hands its dependents and, later, vs_wasm_jar (IMPL-PLAN §3.7)."""

VsInfo = provider(
    doc = "One vs_library target's VS-leg outputs. Every field a Wave-7 jar needs is here from the first prototype.",
    fields = {
        "label": "string: the generator's label form //pkg:name (NOT str(ctx.label), which Bazel 8 renders @@//pkg:name)",
        "ns": "string: the namespace",
        "unit": "string: ns | record | lib (granularity dial; default ns)",
        "unit_digest": "File: the §3.3 unit digest (one line, hex); a dependent's action key reads it as an input",
        "action_key": "File: {:label :leg :key} canonical EDN — the engine-A column of the key-equality table",
        "artifact": "File: the VS-leg artifact (prep: STUB unit record; real: the session-installed leg)",
        "artifact_manifest": "File: <name>.vsjar/META-INF/vs/artifact.edn (§3.7: label, per-leg keys + digests, sister+version, identity)",
        "caps_manifest": "File: <name>.vsjar/META-INF/vs/caps.edn (§3.7: per-ns per-leg proven sets; Layer-1 inferred sets by rvs.tagger, dep leaf facts, aggregate world)",
        "transitive_vsjars": "depset of File: every artifact + manifest in this target's closure (what vs_wasm_jar packs)",
        "transitive_caps": "depset of File: every caps.edn in the closure (consumer ingestion as leaf facts)",
        "java_deps": "depset of JavaInfo-bearing targets' jars (from @deps), carried for the :clj leg and the jar",
    },
)
