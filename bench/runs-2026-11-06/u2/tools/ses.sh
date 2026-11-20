#!/bin/bash
# ses.sh <dev-image.wasm> <requests-file> [<work-dir>] — THE SESSION over the dev image, driven from a file of eval requests
# (procedure.md §1 steps 2-3; the request / answer mechanics are toolchain/fast-loop's, copied). The requests file holds one
# request per blank-line-separated block (an `(in-ns '…)`, a form, a call); each is sent as ONE eval followed by a `stat`
# fence, and the answer row (R = the value's text, E = an error) is printed as `ANSWER <k> <text>` with THE SESSION's
# compile µs (its D row) and the embedder's load µs (its Q row). Rows and stderr stay in <work-dir> (default vs/.work/ses).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; VS="$(cd "$HERE/../../../.." && pwd)"
IMG="$(cd "$(dirname "${1:?usage: ses.sh <dev-image.wasm> <requests-file> [<work-dir>]}")" && pwd)/$(basename "$1")"
REQ="${2:?usage: ses.sh <dev-image.wasm> <requests-file> [<work-dir>]}"
W="${3:-$VS/.work/ses}"; mkdir -p "$W"; W="$(cd "$W" && pwd)"
EMBED="$VS/term/hosts/c/vs-embed"; [ -x "$EMBED" ] || { echo "ses.sh: no $EMBED (vs/term/hosts/c/build)" >&2; exit 2; }
[ -s "${IMG%.wasm}.symtab" ] || { echo "ses.sh: no ${IMG%.wasm}.symtab beside the dev image" >&2; exit 2; }
SES="$W/ses"; rm -rf "$SES"; mkdir -p "$SES"; : > "$W/rows"; : > "$W/err"
IMGSHA=$(sha256sum < "$IMG" | cut -c1-16)
CW="$VS/.work/dev/fast-loop/dev-$IMGSHA.cwasm"; [ -s "$CW" ] || CW="$W/dev-$IMGSHA.cwasm"
coproc EMB { exec "$EMBED" --exec-load abi --cwasm "$CW" --dir "$SES::/" "$IMG" session exec lazy session.vs 2>>"$W/err"; }
i=1
send() { local n; n=$(printf '%s' "$3" | wc -c); printf '%s %d %d\n%s' "$1" "$2" "$n" "$3" >&"${EMB[1]}"; }
req() { local id=$i l ANS=- DUS=0 QUS=0; send eval $id "$1"; send stat $((id + 1)) ''
  while IFS= read -r l <&"${EMB[0]}"; do echo "$l" >> "$W/rows"
    case "$l" in
      "R $id "*) ANS="${l#* * * * * * * }";;
      "E $id "*) ANS="E:${l#* * * * * * * }";;
      "D $id "*" -") DUS=$(echo "$l" | cut -d' ' -f6);;
      "Q $id "*) QUS=$(echo "$l" | cut -d' ' -f4);;
      "S $((id + 1)) "*) break;;
    esac
  done; i=$((id + 2)); echo "ANSWER $((id / 2 + 1)) compile-us=$DUS load-us=$QUS $ANS"; }
# the requests: blocks separated by blank lines
block=""
while IFS= read -r line || [ -n "$line" ]; do
  if [ -z "$line" ]; then [ -n "$block" ] && req "$block"; block=""; else block="${block:+$block$'\n'}$line"; fi
done < "$REQ"
[ -n "$block" ] && req "$block"
exec {EMB[1]}>&-; wait "$EMB_PID" 2>/dev/null; echo "ses.sh: done ($i requests sent; rows in $W/rows, stderr in $W/err)"
