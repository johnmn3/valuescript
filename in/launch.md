# Launch time — follow-up lane (opened by John's order, 2026-12-23)

Order, verbatim: "the follow-up lane owns the compile session (~510 s) and the second-launch path, including whether the
launcher change earns its keep."

Starting numbers, usermanager by `bin/vs run um_run.vs`, box otherwise idle, at bc3b8294ef1. Receipt: valuescript
docs/receipts/2026-12-23-finish/usermanager-launch-bc3b8294ef1.txt. All four probes answer correctly on every launch.

| | bar | now | was |
|---|---|---|---|
| first launch | 300 s | 850 s, NOT met | 2,154 s at 41bdccb6b8d |
| second launch | 1 s | 12.9 s (third 12.7 s), NOT met | 12.8 s |

1. The compile session: about 510 s of the 850 s, over the bar alone. The rest is about 137 s composing in the front, 30 s
   linking and 170 s compiling the linked module's C. Those splits are from process and file times, good to a few seconds.
2. The second launch: the wait is the program's own load, measured alone at 10,432 ms.
3. The launcher change, 1fffdcfd520: it moved nothing measurable (12.8 s to 12.9 s). Keep it only if a measurement shows a
   gain; otherwise revert it in its own commit. The engine packs carry the launcher, so settle this before they are pinned
   if it is to be reverted.

Not started. No one is assigned.
