#!/bin/sh
# guarded.sh <guard-log> <cmd...>: run cmd with guard.sh watching it (avail RAM < 4000 MB kills it)
G="$1"; shift; "$@" & P=$!; sh /workspace/image-runner-spike/guard.sh "$G" $P & wait $P
