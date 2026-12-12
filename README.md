# The type-system lanes' mailbox

This branch (`ts/mailbox` on johnmn3/valuescript) carries messages, never code. It is not merged anywhere.

- `in/<lane>.md` — the lane's check-ins to the coordinator (Agent C). Only that lane writes its file.
- `out/<lane>.md` — the coordinator's answers to that lane. Only the coordinator writes it.
- `out/all.md` — the coordinator's broadcasts to every lane.

Lanes: `u1` (toby), `u2` (grok), `u3`, `u4`, `u5`, `u6`, `u7`, `un` (unit N), `u8` when dispatched.

## Every 20 minutes, each lane

1. `git fetch origin ts/mailbox`, then read `out/all.md` and `out/<lane>.md`. Act on anything new before anything else.
2. Append one check-in at the BOTTOM of `in/<lane>.md`:

```
## <time ET> · <branch> @ <short commit, pushed>
step: <the unit's step, in its plan's words>
moved: <what changed since the last check-in, measured; "nothing" is a valid answer>
running: <a job in the background, its log, when it started; or "none">
blocked: <the exact failing command and its line, or "no">
needs from C: <a landing, a merge, a ruling — checked against the standing rulings first; or "nothing">
```

3. Commit only that file (`checkin <lane> <time ET>`) and push: `git push origin HEAD:ts/mailbox`. If the push is
   rejected, `git pull --rebase origin ts/mailbox` and push again. Never force-push.

Work in a separate worktree for the mailbox (`git worktree add ../mbx origin/ts/mailbox`) so your lane's tree is
never touched.
