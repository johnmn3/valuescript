# Stream 1 / 5 drivers, 2026-11-23 (receipts)

The drivers this lane ran on its box (`/home/user/w/`), kept as the receipts the LOG cites (entries "streams 1 and 5",
2026-11-23 2:30-6:30 PM ET and 6:00-8:05 PM ET). Bash, written before the operator's no-bash ruling: receipts of what
ran, not tools to grow — their logic belongs in the `.vs` build (`docs/build-as-library.md` item 8). Paths inside are
that box's.

| driver                                      | what it ran                                                                                       |
| ------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| `devimg.sh`                                 | CP18's dev image over HEAD:records (refused: 39 stale records)                                    |
| `kcensus.sh`, `parity.sh`                   | K1 census of boot / program_runtime; kernel-encode-parity against wabt                            |
| `probe.sh`, `kleg.sh`                       | probe 1: kernel records, check, linkstream, :redef link; the kernel leg (K1 rebuild, runtime leg) |
| `probe2.sh`, `probe3.sh`                    | probes 2 and 3 (68fdc768, e39123ab): boot re-encode, link, the proof / the library-posture A/B    |
| `proof.sh`, `rewrite.sh`                    | the serial / sliced / split eve mint proof (eve 1-75) and its write-only re-writes                |
| `ab-install.sh`, `ab-fn.sh`, `abB*.sh`      | item 2's A/B installs of eve's bundle (Math/StrictMath out / in / not last)                       |
| `evefull.sh`, `evefresh.sh`, `evefresh2.sh` | the whole eve family minted loader-flavored; re-written into a fresh base; the reach-rule fix     |
