#!/bin/bash
# eve's closure (unit N's unmarked text) re-minted by the installed pair on its own dev image; EVE_MINT_RESUME=1 on a second call
T=/tmp/claude-0/s/958067324748/scratchpad/pin-wt
L=/home/user/eveB-$1.log
cd "$T" || exit 9
echo "START-EVEA-$1 $(git log --oneline -1 | cut -c1-11) $(TZ=America/New_York date '+%-I:%M %p ET')" > $L
[ "$1" = first ] && rm -rf /home/user/eveB
[ "$1" = resume ] && export EVE_MINT_RESUME=1
export VS_CLI_SESSION_IMAGE="$T/src/vs/kernel/wasm/valuescript-dev.wasm"  # the landing's own macro image: my records commit between the two halves moved HEAD:records, the key it is looked up by
bin/vs build eve-mint "$T" "$T/toolchain/eve-closure.txt" "$T/records" /home/user/eveB >> $L 2>&1
echo "RC=$?" >> $L
echo "END $(TZ=America/New_York date '+%-I:%M %p ET')" >> $L
