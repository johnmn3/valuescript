# U2.2 planning readers — status (coordinator note, 2026-11-07 ~5:05 AM ET)

The stopped workflow's journal holds TWO finished area maps (TUP, LV).
The other six readers are being re-run by the coordinator directly
(parallel, read-only, TUP/LV format). Their plan files land at:

- ~/workspace/wt/u22-readers/canonical-form.md (CF/ARM/ST/HOOK/FWD)
- ~/workspace/wt/u22-readers/byte-windows.md (F4/OP68)
- ~/workspace/wt/u22-readers/aggregation-tables.md (F5a/F5p + filewindow B1)
- ~/workspace/wt/u22-readers/fold-split.md (F6a/F6c)
- ~/workspace/wt/u22-readers/emitter.md (F2/F3e/F3r'/OP68/WHY)
- ~/workspace/wt/u22-readers/tooling.md (§1e switches + transform.py B7)

Successor lane: do NOT re-run or duplicate the readers. When all six
files are present, your planning step is the planner merge over all
eight maps: disjoint-form lanes, the order, the three probe pairs,
and the open-decisions list (LV-0's representation decision + its
deciding probe among them).
