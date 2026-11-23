#!/usr/bin/env bash
# Overlay the spike's fork patches (sister-patches/fork/**, files at their sister paths) onto a sister checkout and
# rebuild the fork jars they touch. Stub patches (sister-patches/stubs/**) need no rebuild: build-runner.sh compiles
# them with the sister's stubs/.
#   apply-sister-patches.sh <sister-dir>      (atom.broker@8023e82ae:multi-bodied/teavm, fork jars built once)
# env: GRADLE_INIT (optional --init-script, e.g. maven-mirror.init.gradle)
set -eu
SIS=$(cd "$1" && pwd); HERE=$(cd "$(dirname "$0")" && pwd)
[ -d "$HERE/sister-patches/fork" ] || { echo "no fork patches"; exit 0; }
modules=()
while IFS= read -r f; do
  rel=${f#"$HERE/sister-patches/"}
  if ! cmp -s "$f" "$SIS/$rel"; then
    cp "$f" "$SIS/$rel"
    echo "patched $rel"
  fi
  m=$(echo "$rel" | sed -E 's#^fork/([^/]+)/src/.*#\1#')
  case " ${modules[*]-} " in *" :$m:relocateJar "*) ;; *) modules+=(":$m:relocateJar") ;; esac
done < <(find "$HERE/sister-patches/fork" -type f -name '*.java')
init=(); [ -n "${GRADLE_INIT:-}" ] && init=(--init-script "$GRADLE_INIT")
(cd "$SIS/fork" && ./gradlew ${init[@]+"${init[@]}"} "${modules[@]}" -Pteavm.localNodeJS=true --no-daemon --console=plain)
