# JOB REQUEST — addressed to Toby
# Lane: W3-D PREP (sister runtimes) — CLOSE-OUT PLAN item 5
# Job id: W3-D-3 (glojure v0.7.22)
# STATUS: FILED 2026-11-29. Box rehearsal already ran on this box.
# One heavy leg at a time on J; run after W3-D-2 returns.

1. What runs — from the tree root after checkout of the sha below (do not use @latest):

```
set -eu
echo "TOOLS go=$(command -v go) $(go version)"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
START=$(date +%s)
go build -o glj ./cmd/glj
END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
ls -l glj
sha256sum glj
stat -c 'SIZE-BYTES %s' glj
./glj --version
```

Upstream README installs with `go install …/cmd/glj@latest`; this job pins the peeled v0.7.22 commit instead and uses `go build ./cmd/glj`.

2. Staged from: repo `glojurelang/glojure`, tag `v0.7.22` (annotated tag `25419ebbda05f1f1e34ad00b129712ec44364d0d`) peels to sha `28890e905f38cb8f136e681b920b09abbc5ba1f2`.
   Verified 2026-11-29 1:53 PM ET: `git ls-remote https://github.com/glojurelang/glojure.git refs/tags/v0.7.22 refs/tags/v0.7.22^{}` → tag `25419ebbda05f1f1e34ad00b129712ec44364d0d`, peeled `28890e905f38cb8f136e681b920b09abbc5ba1f2`.

3. Needs: venue J, not hatch. Go 1.24 or higher (go.mod at this pin: `go 1.24`). Module download on a cold cache. Budget: a few minutes (box rehearsal was 15 s with Go 1.27.3). Run after W3-D-2 returns.

4. Expected output (box rehearsal is a reference only, not the venue receipt). On this box: BUILD-EXIT 0, WALL-SEC 15, glj 30087514 bytes, sha256 `12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06`, smoke exit 0 printed `glojure v0.7.22`. The venue sha256 may differ across Go toolchains; record the venue digest even if it is not byte-identical. Do not commit the binary to a valuescript branch.

5. Receipt fields (venue J must fill these; do not copy the box-rehearsal numbers as the receipt):

- LOAD-START:
- LOAD-END:
- WALL-SEC:
- SIZE-BYTES:   (glj)
- SHA256:       (glj)
- SMOKE:        (./glj --version line and exit)
