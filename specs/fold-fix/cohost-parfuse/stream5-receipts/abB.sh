#!/usr/bin/env bash
set -uo pipefail
IMG=/home/user/R/probe/link/byform.wasm; VS=/home/user/valuescript; O=/home/user/w/ab; SB=$O/sb
. /home/user/w/ab-fn.sh
rm -rf $O/B; inst B $SB/toolchain $O/recB $SB
