# batch 9 — a packed table scanned from ordinary VS source, against maps and structs (Nov 16 2026, 12:53–12:55 AM ET)

`t10/flatscan.vs` — a measurement instrument, not Eve's container. 8,192 records; minimum of three plain runs, of two with `-C inlining=y`.

    MEM|packed table in a reserved window|8192|172052 B by construction|kept/record 21
    MEM|vector of 4-key maps|8192|alloc 175689312 B|kept 12869632 B|kept/record 1571
    MEM|vector of structs (int32, float64, boolean)|8192|alloc 11971488 B|kept 3205088 B|kept/record 391

| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| flatscan | packed: i32 column, its offset read once | 10.8 | 7.4 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 810959200 | 3 | 2% |
| flatscan | packed: i32 field through the root's offset slot, every read | 11.2 | 8.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 810959200 | 3 | 13% |
| flatscan | packed: the same through helper fns, let around the recur | 12.0 | 8.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 810959200 | 3 | 2% |
| flatscan | packed: the same through helper fns, nested | 2580 | 1748 | 311 | 0.0 | c3:1145394/1145396 c4:4/4 c5:200016/200015 c7:4/6 | 810959200 | 3 | 11% |
| flatscan | packed: i64 column (fixed-point score) | 10.8 | 7.7 | 0.0 | 0.0 | c3:7/8 c4:4/4 c5:15/14 c7:4/6 | 2432877600 | 3 | 24% |
| flatscan | packed: f64 column | 3708 | 2607 | 461 | 0.0 | c3:2081385/2081387 c4:4/4 c5:200016/200015 c7:4/6 | 1.2164388E9 | 3 | 16% |
| flatscan | packed: u8 column as a test | 10.4 | 7.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 49% |
| flatscan | packed: two fields of the row (i32 + i64) | 13.0 | 9.5 | 0.0 | 0.0 | c3:4/6 c4:4/4 c5:15/14 c7:4/6 | 3243836800 | 3 | 49% |
| flatscan | maps: (:id (nth v r)) + sum | 6469 | 4844 | 1038 | 0.0 | c3:1298215/1298217 c4:600004/600004 c5:996624/996623 c7:4/6 | 810959200 | 3 | 9% |
| flatscan | maps: (:score (nth v r)) + double sum | 6738 | 5635 | 1168 | 0.0 | c3:1298307/1298309 c4:600004/600004 c5:1200016/1200015 c7:4/6 | 1.2164388E9 | 3 | 11% |
| flatscan | structs: int32 field of (nth v r) + sum | 825 | 622 | 144 | 0.0 | c3:98307/98309 c4:4/4 c5:200015/200014 c7:4/6 | 810959200 | 3 | 1% |
| flatscan | structs: float64 field of (nth v r) + double sum | 2168 | 1594 | 208 | 0.0 | c3:498307/498309 c4:4/4 c5:200016/200015 c7:4/6 | 1.2164388E9 | 3 | 11% |
| flatscan | structs: boolean field of (nth v r) as a test | 874 | 642 | 144 | 0.0 | c3:98307/98309 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 15% |
