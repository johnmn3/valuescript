#!/usr/bin/env bash
# Build a sister seat (seat/SisterSeat.java): the Java classes a list names, served to a VS program over a loopback
# socket (vs.cohost.sister). GenSeat writes the seat's dispatch from the list on the JVM, by reflection over the jars;
# build.sh compiles the seat with TeaVM's C target to a module the native host runs (vs-aot --host <out.wasm>).
#   seat.sh <classes.txt> <out.wasm> [<jar>…]
# The jars hold the listed classes (the JDK's own classes need none); build.sh's EJT_* inputs apply.
# Beside <out.wasm>: <out>.vs-src/, a VS namespace a served class (GenSeat), the program's side of the route: a source
# root (VS_LIB_ROOTS) whose namespaces a program requires; VS_SISTER names <out.wasm> to vs.cohost.sister at run time.
set -eu
LIST=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); OUT=$2; shift 2
HERE=$(cd "$(dirname "$0")" && pwd)
CP=""; for j in "$@"; do CP="$CP:$(cd "$(dirname "$j")" && pwd)/$(basename "$j")"; done; CP=${CP#:}
G=$(mktemp -d "${TMPDIR:-/tmp}/sister-seat.XXXXXX"); trap 'rm -rf "$G"' EXIT
mkdir -p "$G/gen" "$G/src"
JC="env -u JAVA_TOOL_OPTIONS javac -nowarn -encoding UTF-8"; J="env -u JAVA_TOOL_OPTIONS java"
$JC -d "$G/gen" "$HERE/driver/sister/GenSeat.java"
VSD="${OUT%.wasm}.vs-src"; rm -rf "$VSD"; mkdir -p "$VSD"
$J -cp "$G/gen${CP:+:$CP}" sister.GenSeat "$LIST" "$G/src/SeatDispatch.java" "$VSD"
cp "$HERE/seat/SisterSeat.java" "$G/src/"
SISTER_CP="$CP" "$HERE/build.sh" SisterSeat "$G/src" "$OUT"
