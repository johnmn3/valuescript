# §3.3 CAS-shaped stand-in (local)

Populated 2026-11-29 from box-rehearsal artifacts (and the endive venue
digest, recorded but not present as bytes). No Bazel has been run on
this box. Blobs are on disk under `cas/<sha256>` and are **not** in
git. The listing is `BLOBS.md`. Action-cache files under `ac/` are
stand-in keys (sha256 of a documented `standin-v1` body), not
`vs.toolchain.build-keys` action keys from IMPL-PLAN §3.3. Trust tier
is `:team/local`.

Wave 5's bazel-remote deployment is held (coordinator 12:31 PM ET);
this directory stays a local stub. Do not treat it as a remote cache
service, and do not commit multi-GB caches here. The rehearsal blobs
on disk are tens of megabytes, gitignored.

Layout:

    cas/<sha256>          blob bytes (gitignored; see BLOBS.md)
    ac/<action-key>       stand-in result manifest (committed)
    manifests/<name>.edn  per-sister manifest (pin, rehearsal, venue, cas, smoke)
    stubs/                sister_runtime Starlark that names each runtime by
                          digest and smoke command (do not bazel this on the box)
    BLOBS.md              path, size, sha256 listing (committed)

The endive venue artifact (sha256 `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943`,
194576 bytes) lives on J and is not on this box; the manifest records
it. A clean-workspace fetch of a venue blob has to wait until those
bytes are on a disk this lane can read — that is a fold-in, not a
blocker for the rehearsal fetch proofs.
