#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
for p in calls reads misc; do $S/bin/cm.sh $S/t2 $p 3; done
