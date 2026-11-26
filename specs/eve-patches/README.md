# eve patches carried by this branch, for eve to commit

- `flat_io.vs` — eve's ValueScript flat-io root (a chunk is a B1 binary), for `adapters/flat-io/vs/src/eve/flat_io.vs`;
  binary-native.md §7.1.6 item 7. Also inside `eve-bin.diff`, with its header updated.
- `eve-bin.diff` — `eve.bin`, eve's binary value (eve `doc/flat/BIN.md`), against eve `claude/zealous-lamport-t99phl`
  `4804aab`: `git apply -p1 eve-bin.diff` from eve's root; binary-native.md §7.2.1.
