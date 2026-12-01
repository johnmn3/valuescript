#!/bin/bash
# rn.sh <label> [extra vs-load flags]  -- native snapshot run, smaps at exit
lab=$1; shift
SO=${SO:-$(cat /tmp/nsm/snapso)}; rm -f /tmp/nsm/out/*
cd /tmp/ns
VS_E_FORM="${FORM:-(+ 1 2 6)}" LD_PRELOAD=/tmp/nsm/shim.so ${VSLOAD:-/tmp/nsm/bin/vs-load} --host --inherit-env --env VSROOT=/tmp/ns --env PWD=/tmp/ns --dir /::/ --image ${IMG:-/tmp/nsm/b/snap.img} "$@" $SO /tmp/nsm/b/snap-img.wasm > /tmp/nsm/o.txt 2>&1
echo "$lab: out=$(head -c 40 /tmp/nsm/o.txt | tr '\n' ' ') $(egrep '^(Rss|Anonymous|Pss_File)' /tmp/nsm/out/vs-load.*.rollup | tr -s ' ' | tr '\n' ' ')"
