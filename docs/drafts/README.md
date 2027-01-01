# Drafts that are not in the release

Patches that were measured and not landed. None of them is applied. Each folder's README has what was measured, on which pair, and what it waits for.
Apply one from the root of the tree with `patch -p1 -F0 < docs/drafts/<folder>/<patch>`; then run the folder's test, where it has one, from `test/vs/`.

| draft | what it does | measured | state |
| --- | --- | --- | --- |
| [java-prelude](java-prelude/README.md) | the search for Java class files leaves the engine pack out | the search, by the interpreter: 4,600 → 100 ms | first of the next landing; needs a front seed and packs |
| [leg-exit-code](leg-exit-code/README.md) | a right run under `VS_ENGINE=wasmtime` on several processors ended with exit code 1 | 1 → 0 | ready; script only |
| [url-decode](url-decode/README.md) | `vs.http.url/decode` scans without a number for each byte | 129,000 characters: 361 → 105 ms | ready; source only |
| [json-strings](json-strings/README.md) 01 to 03, in this order | JSON texts by the runtime's own search, collections by transients | write 173,000 characters of log text: 511 → 6 ms | needs a front seed and packs |
| [records-offsets](records-offsets/README.md) | the build tools read a record without cutting it into strings | 3,405 records: 1,298 → 805 ms | needs a front seed and packs |
| [library-walk](library-walk/README.md) | a library may ask for the update in place in its loops | a `conj`: 11,135 → 399 ns | needs a compiler pair |
| [tests-and-docs](tests-and-docs/README.md) | retired parts of three expected-failure files; the status of a plan | - | 02 needs a look at one expected value |
| [into-onto](into-onto/README.md) | `(into V XF SRC)` builds its outputs apart | faster for many outputs, slower for few | **not to land** as it is |
| [vec-assoc](vec-assoc/README.md) | a transient vector of longs, unboxed | store 190 → 93 ns, three costs beside it | **parked** |

The READMEs say "main" for `958fa00a9e2`, the tree the drafts were measured on; `java-prelude` was measured on the release after it.
