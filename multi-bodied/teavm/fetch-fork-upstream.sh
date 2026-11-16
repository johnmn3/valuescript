#!/usr/bin/env bash
# Restore the TeaVM 0.14.0 test sources and the binary blobs that are not
# stored in this repo. Our own tests stay where they are:
#   core/.../BoxingValueOfInliningTest.java
#   core/.../WasmFunctionBodyLimitTest.java
#   tests/.../NullRefMoveTest.java
# Tag 0.14.0 is the fork base (FORK.md). The published 0.14.1 tag is a
# different tree.
set -eu
ROOT=$(cd "$(dirname "$0")/fork" && pwd)
TAG=${TEAVM_UPSTREAM_TAG:-0.14.0}
URL=${TEAVM_UPSTREAM_URL:-https://github.com/konsoletyper/teavm.git}
DEST=${TEAVM_UPSTREAM_CHECKOUT:-/tmp/teavm-$TAG}
if [ ! -d "$DEST/.git" ]; then
  git clone --depth 1 --branch "$TAG" "$URL" "$DEST"
fi
copy() {
  local rel=$1
  if [ ! -e "$DEST/$rel" ]; then
    echo "upstream has no $rel"
    return 0
  fi
  mkdir -p "$ROOT/$(dirname "$rel")"
  cp -a "$DEST/$rel" "$ROOT/$rel"
}
# Test trees. cp -a over a directory replaces contents; copy the
# directory, then put our tests back from git if the copy removed them.
ours=(
  core/src/test/java/org/teavm/model/optimization/test/BoxingValueOfInliningTest.java
  core/src/test/java/org/teavm/backend/wasm/render/WasmFunctionBodyLimitTest.java
  tests/src/test/java/org/teavm/backend/wasm/gc/NullRefMoveTest.java
)
saved=$(mktemp -d)
for f in "${ours[@]}"; do
  if [ -f "$ROOT/$f" ]; then
    mkdir -p "$saved/$(dirname "$f")"
    cp -a "$ROOT/$f" "$saved/$f"
  fi
done
for rel in tests/src core/src/test classlib/src/test; do
  if [ -d "$DEST/$rel" ]; then
    mkdir -p "$ROOT/$rel"
    cp -a "$DEST/$rel/." "$ROOT/$rel/"
  else
    echo "upstream has no $rel"
  fi
done
# html4j tests, if that module is present upstream
if [ -d "$DEST/html4j" ]; then
  find "$DEST/html4j" -type d -name test -path '*/src/test' | while read -r d; do
    rel=${d#"$DEST/"}
    mkdir -p "$ROOT/$rel"
    cp -a "$d/." "$ROOT/$rel/"
  done
fi
for f in "${ours[@]}"; do
  if [ -f "$saved/$f" ]; then
    mkdir -p "$ROOT/$(dirname "$f")"
    cp -a "$saved/$f" "$ROOT/$f"
  fi
done
rm -rf "$saved"
# Binary blobs the classlib and the gradle wrapper need.
copy gradle/wrapper/gradle-wrapper.jar
copy samples/gradle/wrapper/gradle-wrapper.jar
copy classlib/src/main/resources/org/teavm/classlib/impl/unicode/cldr-json.zip
copy classlib/src/main/resources/org/teavm/classlib/impl/tz/tzdata2026a.zip
echo "restored from $TAG into $ROOT"
