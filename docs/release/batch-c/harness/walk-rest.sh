while pgrep -f walk-r1.sh >/dev/null; do sleep 15; done
bash /var/tmp/batch-c/walk-r2.sh; bash /var/tmp/batch-c/walk-r3.sh; bash /var/tmp/batch-c/walk-r5.sh; echo ALL-WALKS-DONE $(date +%H:%M:%S)
