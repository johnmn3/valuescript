# CTIME8 STATUS — collect RESULT #19 RUN-CHECK line + join the fix (eighth seat; append-only, newest last)

Seat: hatch (coordination only). Times America/New_York. Predecessors: CTIME4 (fix + proof), CTIME5 (graded #15, filed #19), CTIME6 (polled), CTIME7 (re-graded #15 firsthand; shut down under bank-or-restart, 14 min unbanked).

## State inherited (CTIME7/STATUS.md read in full, 2026-11-14 ~19:33 ET)

- All #15 acceptance lines graded green firsthand by CTIME7 from the
  results4/ receipts: vanilla_main forms=23 vrows=23 ✔; a11 forms=24
  vrows=24 ✔ wall 9 s (pre-fix 430 forms / 83 s); hand_vanilla3
  forms=29 ≤ 30 ✔; v1 forms=4 ✔; j1 forms=239 ≥ 80 ✔; j3 forms=410
  ≥ 400 ✔.
- Vanilla output sha: raw sha differs across runs; CTIME7's section
  walk proved 12/13 sections byte-identical incl. code + data; only
  the sourceMappingURL section differs, only in the embedded source
  path (runner cwd). Criterion intent MET.
- ONLY open line: RUN-CHECK. #15's was inconclusive (runner defects:
  bare wasmtime rc=1; `vs run` wrong args rc=2). DISPATCH #19 on
  lane-m/heron-mailbox is the corrected re-run (run-ctime5.sh over the
  banked a11.wasm + vanilla_main.wasm via the vs-mesh route,
  --workers 1, 6-line fixture; PASS = both rc=0 + byte-identical
  non-empty stdout + MAIN line). Results land in the mailbox +
  specs/fold-fix/ctime/ctime4/results5/ on claude/upbeat-fermi-4xc6x4.

## 2026-11-14 ~19:33 ET — seat stood up; poll 1: no ACK, no RESULT

Poll 1 (19:33 ET): tip=748bcb15 ack19=False result19=False
mailbox_bytes=122304. Heron still backed up behind TeaVM legs.
Polling on a ~4 min cadence, banking every poll. On RESULT #19:
verify RUN-CHECK firsthand from the results5/ receipts; PASS →
copy CTIME4 fragments + applier + prove_fix.py into
PAIR7/stage/fragments/ctime/ + JOINS note + LANE COMPLETE.

## 2026-11-14 ~19:40 ET — polls 0–1: no change

Detached poller live (pid 24258), banking to poll19.log on a 4-min
cadence. Check 0 (19:34:49) + check 1 (19:38:50): tip=748bcb15
ack19=False result19=False mailbox_bytes=122304 — mailbox unchanged,
heron has not taken #19 yet. Waiting.

## 2026-11-14 ~19:49 ET — polls 2–3: no change

Check 2 (19:42:51) + check 3 (19:46:52): tip=748bcb15 ack19=False
result19=False mailbox_bytes=122304. Mailbox byte-identical across
all four checks this seat. Poller alive. Waiting on heron's queue.

## 2026-11-14 ~19:53 ET — REDIRECTION (operator's order): mailbox wait OVER; RUN-CHECK moved to the Mac

Polls this seat: checks 0–4 (19:34:49–19:50:53 ET), all
tip=748bcb15 ack19=False result19=False mailbox_bytes=122304 —
mailbox never moved. Coordinator re-checked both venues ~19:49 ET:
heron DARK (frozen since 18:18 ET), kind-hypatia silent, no ACKs
for #19/#12. STOP polling both mailboxes; file nothing new to either.
Poller (pid 24260) killed by explicit PID, confirmed stopped;
poll19.log ends at check 4.

The RUN-CHECK now runs on the operator's Mac: coordinator handed the
operator a one-block dispatch at 19:50 ET that pulls run-ctime5.sh
from the branch and runs it there with BSD shims. Results return
through the coordinator, NOT the mailboxes.

HOLDING: short cycles, banking every 10 min. On the coordinator's
relay of the Mac SUMMARY (expect mesh rc lines + RUN-CHECK PASS or
FAIL): verify against the criteria — both rc=0, outputs
byte-identical + non-empty, MAIN line present. PASS → join
(CTIME4 fragments + apply_fix.py + prove_fix.py →
PAIR7/stage/fragments/ctime/, JOINS note, LANE COMPLETE).
FAIL → bank the verbatim lines and stop.

## 2026-11-14 ~20:01 ET — holding

No coordinator relay yet (Mac run in the operator's hands). Mailboxes
left alone per the redirection. Banking on cadence; still holding for
the Mac SUMMARY.

## 2026-11-14 ~20:09 ET — holding

No coordinator relay yet. Still holding for the Mac SUMMARY;
mailboxes untouched per the redirection.

## 2026-11-14 ~20:17 ET — holding

No coordinator relay yet. Mac SUMMARY still outstanding. Holding;
mailboxes untouched.

## 2026-11-14 ~20:25 ET — holding

No coordinator relay yet. Mac SUMMARY still outstanding. Holding;
mailboxes untouched.

## 2026-11-14 ~20:33 ET — holding

No coordinator relay yet (~43 min since the Mac dispatch went to the
operator at 19:50 ET). Still holding for the SUMMARY; mailboxes
untouched.

## 2026-11-14 ~20:41 ET — holding

No coordinator relay yet. Mac SUMMARY still outstanding. Holding;
mailboxes untouched.

## 2026-11-14 ~20:49 ET — holding

No coordinator relay yet. Mac SUMMARY still outstanding. Holding;
mailboxes untouched.

## 2026-11-14 ~20:57 ET — holding

No coordinator relay yet (~67 min since the Mac dispatch). Mac
SUMMARY still outstanding. Holding; mailboxes untouched.

## 2026-11-14 ~21:05 ET — holding

No coordinator relay yet. Mac SUMMARY still outstanding. Holding;
mailboxes untouched.

## 2026-11-14 ~21:01 ET — holding

No coordinator relay yet. Mac SUMMARY still outstanding. Holding;
mailboxes untouched. (Header times in the last few entries ran a few
minutes ahead of the clock; this entry's time is read from the clock.)

## 2026-11-14 ~21:06 ET — holding

No coordinator relay yet. Mac SUMMARY still outstanding. Holding;
mailboxes untouched.
