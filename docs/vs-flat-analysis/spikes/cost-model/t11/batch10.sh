#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
cd $S/t11 && VS_TEST_DIR=$S/t11 VS_TEST_TIMEOUT=180 /home/user/valuescript/bin/vs test -v flat_read_levers
echo "vs test rc=$?"
