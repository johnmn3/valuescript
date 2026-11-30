# Clean-workspace fetch + smoke — concrete plan

This is the W3-D prep-gate fetch proof. It is not the Wave 3 campaign
gate (that one goes through W2-A's real CAS). Until W2-A lands, the
layout is the local-directory stand-in at
`lanes/sister-runtimes/cas-standin/` (tier-2 shaped: `cas/<sha256>`,
`ac/<action-key>` → manifest), or the same shape on the venue's big
disk.

Do this after W3-D-1's artifact (and digest) come back. Repeat for
each later runtime. No local compile in the proof workspace.

## Steps (endive first)

1. On the venue (or in a new empty directory on the box that contains
   *only* the stand-in, not the valuescript tree):
   - take the sha256 `D` and the `vs-interp` bytes from the W3-D-1 result
   - put the bytes at `cas-standin/cas/<D>`
   - write `cas-standin/manifests/endive.edn` from TEMPLATE.edn, filling
     pin, WALL-SEC, loadavg, size, sha256, smoke, and `:cas {:blob D}`
2. Create a clean workspace directory with no source tree, no `cc`,
   no Java requirement for the proof itself:
     `PROOF=$(mktemp -d)`
     `cp cas-standin/cas/<D> "$PROOF/vs-interp"`
     `chmod +x "$PROOF/vs-interp"`
3. Verify the fetch is digest-exact:
     `test "$(sha256sum "$PROOF/vs-interp" | awk '{print $1}')" = "<D>"`
4. Smoke, no build:
     `"$PROOF/vs-interp"` (stderr should contain `usage: vs-interp`)
5. Evidence to bank in REPORT.md and the mailbox: the `cp`/`sha256sum`
   commands, the matching digest, the usage line, and a statement that
   the proof directory had no `spike/chicory-selfhost` sources and did
   not run `cc` or `aot/out/build`.

Until the first digest exists, this plan is ready but not executed.
A later Wave 3 pass replaces step 1 with a get-by-digest from W2-A's
real CAS (and a tier-3 fake-remote directory until Wave 5).
