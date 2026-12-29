# Private functions named by what they are, not by where they lay

2026-12-29, for the release train. The functions of a `letfn` and a `defn` inside a branch are named by the compiler
(`src/vs/kernel/wasm/program_runtime.vs`, `lf_name`, `hb_lift`). The name held the address of the function's node in the
compiler's memory, so it differed from run to run, and two sessions could give one name to two functions. It is now the
function's number in its form, the digest of the form's text (`boot.vs` hands the text over, `ses_unit`), and a hash of the
function's own content.

`main` compiles all of a program's files in one session, so it does not answer wrong for this today. It has to be fixed before
a front that puts a program together from records of several sessions lands: that one ran one file's function for another's.

| test | compiler | result |
| --- | --- | --- |
| `test/hosts/private-names/session.vs` | `main` 958fa00a9e2's session image with this commit's functions in place of its own | PASS, 17 of 17 (`session-on-main.out.txt`) |
| `private-names/session.vs`, `driver.vs`, `letfn.vs`, `closure-names/mixing.vs` | the session image of 3ecb5486b with the same functions | PASS: 17, 16, 5, 8 |
| `closure-names/driver.vs` | the same | FAIL (1) of 6, the known gap below (`closure-names-gap.out.txt`) |

**No pair was built.** The functions were emitted from source and put into the image; the C compiler was a local folder, a
stand-in for the hosted one. Not run: `vs run` programs on `main`'s own CLI, the battery, the host smoke, the suite.

**The closure gap, known and not fixed here.** A closure (`clo-…`) is named by its content, and a function inside it that has a
name of its own puts the session's count of such functions into that content. One text can get two names: a second record,
and a compile after an edit above it. One name for two bodies would be the wrong answer; `mixing.vs` tries the nearest cases
and passes, which is a test and not a proof. This commit changes no closure's name.

The full receipt (red runs, the first version, scripts), the handoff and the landing commands are in this folder on
`claude/dreamy-meitner-3h03ct-backup`.
