# scripts/the-link — the chain's mini programs and the battery gates' module reader

No step of a build runs anything here but the minis. The Python twins of the toolchain's `.vs` tools (the link's
merge2 / dropdel / streamdiff / scan-leaflike, `kept.py`, `write-manifest.py`, `symtab.py`, `member-src.py`,
`attach-names.py`, `symbolize.py`) were retired once each `.vs` port was byte-identical to it; the last of them after
the Phases 1–4 landing's run (`613a3c58`, CAMPAIGN-REMAINDER.md).

| file          | what                                                                                                  |
| ------------- | ----------------------------------------------------------------------------------------------------- |
| `wasmlite.py` | the wasm module reader of the Python battery gates (`check-abi`, `check-imports`, `check-import-dag`) |
| `mini/`       | the six mini programs the chain compiles with generation 1                                            |
