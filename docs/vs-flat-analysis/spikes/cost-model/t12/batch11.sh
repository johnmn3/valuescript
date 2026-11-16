#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
$S/bin/cm.sh $S/t12 everead 3
$S/bin/cm.sh $S/t12 everead2 3
CM_INLINE=0 $S/bin/cm.sh $S/t12 everead_f64 1
