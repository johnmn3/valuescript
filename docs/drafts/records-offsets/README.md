# Reading a build record without cutting it into strings (draft, not compiled)

Commit 862c501d rebased on main `958fa00a9e2` (`src/vs/toolchain/records.vs`). Its own receipt, 2026-11-26: parsing in the full check
21,076 → 12,085 ms over 17,610 records. Repeated 2026-12-30 on 3,405 real records, twelve passes a
side in turn: 1,298 → 805 ms (medians), 447,710 → 186,490 allocations, 0 records read differently ([receipt](../raw/json-and-records.txt)). It speeds the build tools, not programs. `records.vs` is a front source, so it
needs a new front seed and packs: carry it with a landing that makes them anyway.

`records_read_record_test.vs` passes on main's pair and must pass after the change.
