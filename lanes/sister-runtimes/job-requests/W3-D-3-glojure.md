# JOB REQUEST — addressed to Toby  (DRAFT — file after W3-D-2; one heavy leg at a time)
# Lane: W3-D PREP (sister runtimes)
# Job id to assign: W3-D-3 (glojure v0.7.22)

1. What runs — from the tree root after checkout of the sha below (do not use @latest):

```
set -eu
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
echo "TOOLS go=$(command -v go) $(go version)"
START=$(date +%s)
go build -o glj ./cmd/glj
END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
ls -l glj
sha256sum glj
./glj --version
```

Upstream README installs with `go install …/cmd/glj@latest`; this job pins the peeled v0.7.22 commit instead and uses `go build ./cmd/glj`.

2. Staged from: repo `glojurelang/glojure`, tag `v0.7.22` (annotated tag `25419ebbda05f1f1e34ad00b129712ec44364d0d`) peels to sha `28890e905f38cb8f136e681b920b09abbc5ba1f2`.
   Verified 2026-11-29 5:38 AM ET: `git ls-remote --tags https://github.com/glojurelang/glojure.git` shows both the tag and the peeled `^{}` commit.

3. Needs: venue, not hatch. Go 1.24 or higher (go.mod at this pin: `go 1.24`). Module download on a cold cache. Budget: a few minutes. File only after W3-D-2 returns.

4. Outputs: WALL-SEC, LOAD-START/END, size and sha256 of `glj`, and the `./glj --version` line. Do not commit the binary to a valuescript branch.
