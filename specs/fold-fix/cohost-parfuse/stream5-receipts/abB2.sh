#!/usr/bin/env bash
set -uo pipefail
IMG=/home/user/R/probe/link/byform.wasm; VS=/home/user/valuescript; O=/home/user/w/ab
. /home/user/w/ab-fn.sh
rm -rf $O/B2; inst B2 $O/sb2/toolchain $O/recB $O/sb2
