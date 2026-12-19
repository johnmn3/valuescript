#!/bin/bash
# landing 32 = the lean pair C: link only, over the records pair dde1b3739bf83862 minted (change list: NONE)
cd /tmp/claude-0/s/958067324748/scratchpad/pin-wt || exit 2
C=$(git log --format=%h -1)
( TZ=America/New_York date "+START32 $C %-I:%M %p ET"; rm -rf /home/user/land-32; bin/vs build --jobs 4 --land /home/user/land-32 "$C"; echo "RC=$?"; TZ=America/New_York date '+END %-I:%M %p ET') > /home/user/land-32.log 2>&1
