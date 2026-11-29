# JOB REQUEST — addressed to Toby
# Lane: W3-D PREP (sister runtimes) — CLOSE-OUT PLAN item 5
# Job id: W3-D-3 (glojure v0.7.22)
# STATUS: RE-FILED 2026-11-29 2:11 PM ET, self-contained. This supersedes the
# 1:54 PM ET filing, which FAILED on J with `go: command not found` (exit 127).
# This job brings its own official Go 1.24.13 toolchain into the venue work
# dir, checks the published sha256, and puts it on PATH for this job only.
# Install nothing system-wide on J.

1. What runs — from a venue work dir (not hatch). Detect arch with `uname -m`,
   fetch the matching official Go 1.24.13 linux archive from go.dev, verify
   sha256, unpack next to the checkout, then build at the pin with a
   reproducible flag set. Do not use `@latest`. Do not use any Go already on J.

```
set -eu
# official go1.24.13 linux archives, sha256 from https://go.dev/dl/?mode=json
# (read 2026-11-29 2:10 PM ET).
case "$(uname -m)" in
  x86_64)  GOARCH=amd64; WANT=1fc94b57134d51669c72173ad5d49fd62afb0f1db9bf3f798fd98ee423f8d730 ;;
  aarch64|arm64) GOARCH=arm64; WANT=74d97be1cc3a474129590c67ebf748a96e72d9f3a2b6fef3ed3275de591d49b3 ;;
  *) echo "unsupported uname -m $(uname -m)"; exit 3 ;;
esac
TGZ=go1.24.13.linux-${GOARCH}.tar.gz
WORKDIR=${VENUE_OUT:-/tmp/w3d3-glojure}
mkdir -p "$WORKDIR/dl" "$WORKDIR/src"
echo "TOOLS uname=$(uname -m) -> $GOARCH"
echo "FETCH $TGZ"
curl -fsSL "https://go.dev/dl/${TGZ}?mode=file" -o "$WORKDIR/dl/${TGZ}"
GOT=$(sha256sum "$WORKDIR/dl/${TGZ}" | awk '{print $1}')
echo "TARBALL-SHA $GOT"
test "$GOT" = "$WANT"
echo "TARBALL-SHA-OK"
tar -C "$WORKDIR" -xzf "$WORKDIR/dl/${TGZ}"
export PATH="$WORKDIR/go/bin:$PATH"
export CGO_ENABLED=0
echo "TOOLS go=$(command -v go) $(go version)"
# checkout of the staged sha lands in $WORKDIR/src if not already the cwd
if [ ! -d .git ]; then
  echo "expected to be run from the staged glojure checkout of the sha in (2)"
  exit 3
fi
echo "PIN $(git rev-parse HEAD)"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
START=$(date +%s)
CGO_ENABLED=0 go build -trimpath -ldflags=-buildid= -o glj ./cmd/glj
END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
ls -l glj
sha256sum glj
stat -c 'SIZE-BYTES %s' glj
./glj --version
```

2. Staged from: repo `glojurelang/glojure`, tag `v0.7.22` (annotated tag `25419ebbda05f1f1e34ad00b129712ec44364d0d`) peels to sha `28890e905f38cb8f136e681b920b09abbc5ba1f2`.
   Verified 2026-11-29 1:53 PM ET: `git ls-remote https://github.com/glojurelang/glojure.git refs/tags/v0.7.22 refs/tags/v0.7.22^{}` → tag `25419ebbda05f1f1e34ad00b129712ec44364d0d`, peeled `28890e905f38cb8f136e681b920b09abbc5ba1f2`.

3. Needs: venue J, not hatch. Network to fetch the official Go tarball named above. No system Go, and no system-wide install — the toolchain lives under `$WORKDIR/go` for this job only. Disk: the amd64 tarball is 78709986 bytes. Budget: a few minutes after the download (box builds were 18 s then 1 s).

4. Expected output (box rehearsal of this exact flag set and toolchain, 2026-11-29 2:10:48–2:11:07 PM ET, two independent builds, BYTE-IDENTICAL): go1.24.13 linux/amd64; `glj` 28580370 bytes, sha256 `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067`; smoke exit 0, `glojure v0.7.22`. A venue linux/arm64 build will use the arm64 tarball and will have a different `glj` digest; record whatever the venue produces. Do not commit the binary.

5. Receipt fields (venue J must fill these; do not copy the box numbers as the receipt):

- UNAME / GOARCH / TARBALL-SHA (must equal the published value above)
- TOOLS go version
- LOAD-START:
- LOAD-END:
- WALL-SEC:
- SIZE-BYTES:   (glj)
- SHA256:       (glj)
- SMOKE:        (./glj --version line and exit)
