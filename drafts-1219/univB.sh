#!/bin/bash
# THE RE-STAMP's first half: the universe re-minted by the installed pair
T=/tmp/claude-0/s/958067324748/scratchpad/pin-wt
cd "$T" || exit 2
( TZ=America/New_York date "+START-UNIV $(git log --format=%h -1) %-I:%M %p ET"; bin/vs build mint "$T" "$T" "$T/.work/vs-build/restamp-mint" "$T/records" --into-existing --jobs 4 universe; echo "RC=$?"; TZ=America/New_York date '+END %-I:%M %p ET') > /home/user/univB.log 2>&1
