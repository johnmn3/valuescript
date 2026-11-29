#!/usr/bin/env bash
# W3-B venue job: PARSE-ONLY check of the generated Starlark tree (bazel/gen/) under host Bazel.
# No build, no actions. W3-A's skeleton and W3-C's rules_vs do not exist yet, so this script makes a
# THROWAWAY workspace in a temp dir with a stub @rules_vs whose vs_library is an attribute schema only
# (it declares no actions and no implementation logic: it is a parse harness, not rules_vs). It answers:
#   1. do all bazel/gen/**/BUILD.bazel files load and parse (bazel query //bazel/gen/...)?
#   2. do every target's deps and //:src/... srcs labels resolve (bazel query 'deps(//bazel/gen/...)')?
#   3. P2: which include() label form Bazel accepts for deps.MODULE.bazel.
# Run from the repo root of the staged checkout. Needs: bazel (or bazelisk) 8.x on PATH. Writes only under $TMPDIR.
set -u
ROOT=$(pwd)
OUT=${OUT:-$ROOT/w3b-parse-check.log}
exec > >(tee "$OUT") 2>&1
echo "W3-B parse check  root=$ROOT  sha=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)  bazel=$(bazel --version 2>&1 | head -1)"
run_case() {  # $1 = case name, $2 = include label
  local WS; WS=$(mktemp -d); local STUB; STUB=$(mktemp -d)
  cp -r "$ROOT/bazel" "$ROOT/src" "$WS/"; cp "$ROOT/bazel.lock.edn" "$WS/" 2>/dev/null
  mkdir -p "$STUB/vs"; : > "$STUB/BUILD.bazel"; : > "$STUB/vs/BUILD.bazel"
  echo 'module(name = "rules_vs", version = "0.0.0-parse-stub")' > "$STUB/MODULE.bazel"
  cat > "$STUB/vs/defs.bzl" <<'BZL'
# PARSE STUB — attribute schema only, no actions. Not rules_vs.
def _noop(ctx):
    return []
vs_library = rule(implementation = _noop, attrs = {
    "ns": attr.string(), "srcs": attr.label_list(allow_files = True), "deps": attr.label_list(),
    "sisters": attr.string_list(), "unit": attr.string(), "caps": attr.string_list_dict(),
})
BZL
  cat > "$STUB/vs/extensions.bzl" <<'BZL'
# PARSE STUB — tag schemas only.
def _ext(mctx):
    pass
_t = tag_class(attrs = {"lock": attr.label(), "requests": attr.string_list()})
deps = module_extension(implementation = _ext, tag_classes = {"maven": _t})
pip = module_extension(implementation = _ext, tag_classes = {"requirements": _t})
go = module_extension(implementation = _ext, tag_classes = {"modules": _t})
BZL
  cat > "$WS/MODULE.bazel" <<EOF
module(name = "valuescript_parse_check")
bazel_dep(name = "rules_vs", version = "0.0.0-parse-stub")
local_path_override(module_name = "rules_vs", path = "$STUB")
include("$2")
EOF
  echo 'exports_files(glob(["src/**"]) + ["bazel.lock.edn"])' > "$WS/BUILD.bazel"
  echo "## case $1: include(\"$2\")"
  ( cd "$WS" && bazel query '//bazel/gen/...' --output=label > q.txt; echo "query rc=$? targets=$(wc -l < q.txt)"
    bazel query 'deps(//bazel/gen/...)' --output=label > d.txt; echo "deps rc=$? labels=$(wc -l < d.txt) src-files=$(grep -c '^//:src/' d.txt)"
    bazel shutdown >/dev/null 2>&1 )
  rm -rf "$WS" "$STUB"
}
run_case A "//bazel/gen:deps.MODULE.bazel"
run_case B "//:bazel/gen/deps.MODULE.bazel"
echo "expect: query rc=0 and targets = vs_library calls in bazel/gen ($(cat $(find "$ROOT/bazel/gen" -name BUILD.bazel) | grep -c '^vs_library('))"
