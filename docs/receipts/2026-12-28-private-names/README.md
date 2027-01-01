# Private functions keep to their own file: the fix, and the test before and after

2026-12-28. Producer: `src/vs/kernel/wasm/program_runtime.vs`, `lf_name` (the functions of a `letfn`) and `hb_lift` (a
`defn` inside a branch). Test: `test/hosts/private-names/driver.vs`. What was wrong and where it came from:
`docs/receipts/2026-12-28-backup/PRIVATE-NAMES.md`.

A private function was named by the address of its node in the compiler's memory. Two sessions can use one address, so two
functions could get one name, and a linked program kept one of the two. The name is now the function's number in its form,
the digest of the form's text, and a hash of the function's own content. None of the three depends on what the session
compiled before.

| run | compiler | result |
| --- | --- | --- |
| `red.out.txt` | the pair of 3ecb5486b as it is | FAIL (4) of 5 checks, a short form of the driver (`red.vs.txt`): `both` answers `:a1 :a2 :a1 :b2`, exit 0 |
| `first-version-red.out.txt` | the first version of this fix | `both` right; stopped after the first refused writes (RECORDS-LOST) |
| `green.out.txt` | the fix as committed, the driver in two halves | PASS, 16 of 16 checks |
| `green-whole.out.txt` | the same, the driver as committed in one run | PASS, 16 of 16 checks |

The first version still failed after an edit: a fn that can call itself holds a number the session counts up, and that
number was in the content hash. `$lf_cid` now hashes which fn of its own node it is. A closure's name still hashes the
number, as before; no closure's name changes with this commit.

**What was run, exactly.**

- No pair was built. The compile session ran the session image of 3ecb5486b (kernel source ff86eb2 of the scratch history)
  with the changed functions of `program_runtime.vs` and `boot.vs` emitted from source and put in place of its own
  (`splice.log.txt`), built natively. `VS_CLI_SESSION_IMAGE` names the image to `vs run`. The rest of that `vs` is as it was.
- The driver ran first in two halves side by side, then whole, each time from an empty record store.
- The C compiler is the local folder, a stand-in for the hosted one.
- Not run on this commit: the battery, the host smoke, the whole suite.

## 2026-12-29: one file, edited. `main` and the release candidate answer wrong too

I had written that only a front with records per file is affected. That was read from the source, not run, and it is wrong.

    (defn k [n] (letfn [(g [x] (if (pos? x) (h (dec x)) :k1)) (h [x] (g x))] (g n)))

| launch | the file holds | `main` 958fa00a9 | the release candidate | `main` with the fix |
| --- | --- | --- | --- | --- |
| 1 | `k` | `:k1` | `:k1` | `:k1` |
| 2 | `k a` | `:k1 :a1` | `:k1 :a1` | `:k1 :a1` |
| 3 | `a b` | **`:a1 :a1`, exit 0** | **`:a1 :a1`, exit 0** | `:a1 :b1` |

- `a`'s record, kept from launch 2, and `b`'s, made in launch 3, hold the same two private names. Each launch compiles in a
  fresh session, and the session puts `b` where the one before had put `a`. One launch, one session and one file are enough.
- The second sequence (`k m`; `k m a`; `k a b`) fails the same way on both trees, on `main` in two runs of two. A launch of
  the unchanged file afterwards repeats the wrong answer.
- Other edits on `main` were right, their addresses did not meet: `edit` in `replaced-main.out.txt`, six launches of a growing
  file, 180 names of nine larger functions. How often a user meets it is not known.
- Test: `test/hosts/private-names/replaced.vs`, both sequences, answers and names. `main`: **FAIL (4) of 12**
  (`replaced-main-test.out.txt`). `main` with the fix: **PASS, 12 of 12** (`replaced-fixed-test.out.txt`).
- How it ran: an installed home, no VS_* switch, the C compiler from the local folder (a stand-in). The candidate has no
  packs: its front, dev image and core were built natively here, for the test only. "With the fix" is no pair: `main`'s dev
  image with the functions of 181be57c9 put in place (`fx.sh.txt`), named by VS_CLI_SESSION_IMAGE.
- `main`'s `vs run` lets no program start another (`no host serves op family :proc`), so the test is compiled and run with the
  host bridge on (`rp.sh.txt`). HANDOFF.md had the wrong commands for `main`; corrected.
- Two runs of the candidate were void (the box ran out of memory with two at a time) and were run again alone.

## 2026-12-29: the loose ends

The same session image as above (built again from the committed sources, the same sha256 b1d5f9a5…), the same stand-in C
compiler, no pair. "Shipped" is the pair of 3ecb5486b without the fix.

| test | shipped | with the fix | log |
| --- | --- | --- | --- |
| `private-names/session.vs`, the names themselves | FAIL (12) of 17 | PASS, 17 of 17 | `session-*.out.txt` |
| the same, on the first version of the fix | | FAIL (1): the shared key | `session-shared-key-red.out.txt` |
| the same, the fix put in `main`'s own session image (958fa00a9e2) | not run | PASS, 17 of 17 | `session-on-main.out.txt` |
| `private-names/letfn.vs`, a sibling added, turned round, removed | PASS, 5 of 5 | PASS, 5 of 5 | `letfn-*.out.txt` |
| `closure-names/mixing.vs`, closures of different sessions in one program | PASS, 8 of 8 | PASS, 8 of 8 | `mixing-*.out.txt` |
| `closure-names/driver.vs` | not run | FAIL (1) of 6: the known gap | `closure-names-gap.out.txt` |
| `private-names/twice.vs`, one text twice in a file | FAIL (4) of 5 | FAIL (4) of 5, the same four | `twice-*-red.out.txt` |

`letfn.vs` and `mixing.vs` pass without the fix too: they hold what works, they do not prove the fix. `session.vs` and
`driver.vs` are red without it.

**Names from one compile to the next** (`session.vs`). The same file gives the same names compiled again, form by form,
after another file's forms, and in two sessions at once. `load` is how a first launch hands a file over; form by form
(`eval`) is how the by-form build and the fast loop do. The by-form build itself was not run: it needs a pair.

One thing of a session's past does show: a form that is replaced and comes back in the same session gets the next numbers
(3 and 4 where a fresh session gives 1 and 2), because the first two are still loaded.

**The shared key.** The first version counted a form's functions under `\x01fn:`, the mark under which the compiler keeps
which names are functions. No program could be made to show a wrong answer: a program's names carry their namespace, and
the key is eight hex digits. So the regression test reads the source: the mark must stand in one place only. It fails on the
first version and passes now.

**The closure gap.** A closure (`clo-…`) is named by its content, and a function inside it that has a name of its own puts
the session's count of such functions into that content. So one text can get two names (`closure-names/driver.vs`: "the same
function in two files is one closure: 2, not 1").

- Risk: an extra record, and a function compiled again after an edit above it. Two private names for one body is not a wrong
  answer.
- The wrong answer would be one name for two bodies. The case nearest to it was tried: two files alike but for the outer
  function's body, whose inner functions are the same text and call the outer one. The inner ones got different names, and the
  programs answered right in both orders, with a function put in above and taken out, and with one of two sharers edited.
- That is a test, not a proof. Names are 64-bit hashes, and the hash stops at depth 400 (`$cidh`). Bodies that differ only
  under 420 nested vectors or 260 nested calls still got two names.
- It is older than this fix and unchanged by it. The change that removes it (hash a closure's own slot by its place, as a
  private name's now is) would rename closures and re-mint their records, so it is not in this commit.

**One text twice in a file: a separate defect, not from the names, not fixed here.** Found while testing. The same with and
without the fix (`twice.vs`, FAIL 4 of 5 on both).

- `(swap! at conj (count @at))` twice in one `.clj` file is right. One of the two lines deleted, the next launch still runs
  both: `[:a 1 2]`, not `[:a 1]`, exit 0. **A wrong answer.**
- With a `letfn` in the line, the first launch does not start (exit 1): the record writer leaves the two statements without a
  record, the program is linked whole, and that program stops.
- The order of launches matters: one line, then the plain line twice, then the `letfn` line twice passes
  (`twice-other-order.out.txt`).

Likely cause of the first, read from the source and not proven: `own-records` in `src/vs/toolchain/records.vs` finds a form's
records by the form's text, and when the file holds that text once it takes every record of it (`(= n 1) [v]`), the deleted
line's too. That function came with a3bbd316e, in this backup line. It is not in `main`, not in the
release candidate and not at the head of `claude/dreamy-meitner-3h03ct`.

**Tried on `main` 958fa00a9 and on the release candidate: absent, 12 of 12 launches right on each.** Three launches a case (twice, one
deleted, twice again), the plain line and the `letfn` line, in a required `.clj` and in the program file (`dup.sh.txt`, `duplicate-line-main.out.txt`, `duplicate-line-candidate.out.txt`).
So it is a **known gap of the per-file records front, to fix before any release takes that front**. The third branch was not tried.
`driver.vs` has the case where a macro makes the two bodies differ, and passes.

**The link check of the splice tool.** "Every link must match the port's body" is in `splice2.py.txt` here and nowhere
else. The tool that made the first images (`splice.py.txt`, in the backup receipts) does not have it. Both are scratch
tools for tests without a pair. No build step uses them, and no product check does what they do.

**On `main`.** The fix as one commit is on `claude/dreamy-meitner-3h03ct-backup-private-names-on-main` (181be57c9). Its thirteen functions are the ones tested
above. `session.vs` passes on `main`'s session image with them; the drivers that start whole programs were not run on `main`.

## Decisions of 2026-12-29

- **Option 1 (three compile sessions side by side) is dropped** as a way to halve the first page, by John's ruling. No front was
  built to time it. From the measured parts it comes to 385 to 395 s, and half of the last launch is 277,754 ms. The code
  (`front10`: 902c40668, 2cc86602a) stays in the backup branch, not built, not merged.
- **Option 3 (the filled library store) was finished and recorded**, not dropped: launch 2 failed (no page, ended after
  1,410,726 ms) and the JVM took 4,740 and 5,265 ms. `docs/receipts/2026-12-28-stored-libraries`. The filled launch ran once.

**Seen, not looked into.** Nested calls take longer than their number to compile: a function of 10, 12 and 14 nested `(+ 1)`
took 0.74, 2.27 and 8.03 s in one compile session of `main`'s session image; 16 did not end in 25 s.

- **The naming fix is in this release** (John, option B). It was first deferred, on my statement that `main` is not affected, which
  is wrong (above).
- **The sibling-`let` fix is already in the current release** (landing #27, 12 of 12). Not to be added again.

**Known limitations, recorded:** `test/hosts/closure-names/driver.vs` red, 1 of 6 (one closure, two names; no wrong answer
found); `test/hosts/private-names/twice.vs` red, 4 of 5, on the per-file records front only.

**Run on a linked pair, 2026-12-29.** Landing #29's pair `a6564d81a53a08e6` holds the fix, with no splice and no stand-in compiler:
`session.vs` 17 of 17, `replaced.vs` 12 of 12, `letfn.vs` 5 of 5, `twice.vs` 5 of 5, `driver.vs` 15 of 16 (`it changes no name
below it`, the documented red), `closure-names/mixing.vs` 8 of 8, `closure-names/driver.vs` 4 of 6 (its two documented reds). Times and the
two runs of `driver.vs`: [its receipt](../2026-12-29-landing-29/README.md). Still to do on that pair: the battery, the host smoke and
the whole suite. The handoff is `HANDOFF.md`.
