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
