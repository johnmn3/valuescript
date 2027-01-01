# Decoding a URL component without building a number for each byte

`vs.http.url/decode` looks at every byte, and in a namespace marked `{:vs/lang true}` its counter was allocated again and again. The scan for the next `%`
is now a small function whose counter stays a machine integer. Source only; no pair needed (the file is no row of `front.sources`).

129,000 characters, three rounds in turn under wasmtime (2026-12-30): 686, 345, 361 ms → 106, 105, 105 ms; allocations 292,271 → 80,864.
Old and new agree on 600 texts, and `test/vs/url_test.vs` passes, 57 of 57, on a renamed copy with the patch.
