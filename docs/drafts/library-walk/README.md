# Loops in `vs.` libraries build a new collection at every `conj`

In a program, `(loop … (recur (inc i) (conj v i)))` updates the vector in place. In any namespace whose name begins with `vs.` it does not, and each
`conj` makes 4.06 allocations. The rule is meant for the compiler's own files (`analyzer.vs:7178`), and it takes the libraries with them.

Proof: with only that name test off, in a copy of the builder, the same loop in a `vs.` namespace made 0 allocations.

`01-opt-in.patch` lets a library ask for the update in place with `{:vs/auto-walk true}`. It marks no library, so by itself it speeds nothing up. It
also repairs the opt-out `{:vs/auto-walk false}`, which is never honoured today: the code compares the wrong text. Measured in the pair
`846a5b2384a40031` ([receipt](../raw/library-walk-pair.txt)), 20,000 `conj` in a loop:

| namespace | allocations | ns a `conj` |
|---|---|---|
| `vs.` with no mark | 81,223 | 11,135 |
| `vs.` with `{:vs/auto-walk true}` | 705 | 399 |
| a program's own | 705 | 407 |
| a program's own with `{:vs/auto-walk false}` | 81,223 | 11,425 |

`library_walk_marks_test.vs`: 8 of 8 on that pair; on main 6 of 8, the two failures being the two marks.
