# CAS stand-in blob listing

Blobs themselves are **not** in git (`cas-standin/cas/.gitignore`). This file lists every digest the lane has measured.
Written 2026-11-29 on the box. No numbers invented.

| name | sister | kind | size-bytes | sha256 | cas path | on disk | in git |
|---|---|---:|---:|---|---|---|---|
| endive-rehearsal-vs-interp | endive | rehearsal | 178720 | `fa70c33ea714e51f0d2daacfed90047a00ba1b25ba8a9dc1ffa12d63dd573f56` | `cas-standin/cas/fa70c33ea714e51f0d2daacfed90047a00ba1b25ba8a9dc1ffa12d63dd573f56` | yes | no |
| wasm-cpython-rehearsal-python.wasm | wasm-cpython | rehearsal | 29336504 | `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00` | `cas-standin/cas/739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00` | yes | no |
| glojure-reproducible-glj | glojure | canonical / reproducible rehearsal | 28580370 | `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067` | `cas-standin/cas/223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067` | yes | no |
| glojure-rehearsal-glj | glojure | historical rehearsal (go 1.27.3, no trimpath) | 30087514 | `12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06` | `cas-standin/cas/12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06` | yes | no |
| teavm-rehearsal-core-0.14.1-c1.jar | teavm | rehearsal | 3006675 | `1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63` | `cas-standin/cas/1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63` | yes | no |
| teavm-rehearsal-classlib-0.14.1-c1.jar | teavm | rehearsal | 17731323 | `b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62` | `cas-standin/cas/b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62` | yes | no |
| teavm-rehearsal-tools-core-0.14.1-c1.jar | teavm | rehearsal | 68350 | `b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e` | `cas-standin/cas/b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e` | yes | no |
| wasm-cpython-venue-python.wasm | wasm-cpython | venue | 29338256 | `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7` | `cas-standin/cas/9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7` | NO | no |
|  |  |  |  |  |  |  | note: Venue binary is on J; not retrievable without ssh. Manifest only. Matches neither SOURCES d87211f0… nor rehearsal 739110bc…. |
| endive-venue-vs-interp | endive | venue | 194576 | `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943` | `cas-standin/cas/1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943` | NO | no |
|  |  |  |  |  |  |  | note: Venue binary is on J (/home/john/j/w3d1-endive-job/); not retrievable without ssh. Manifest only. |
| glojure-venue-glj | glojure | venue (J receipt; original filed script, Go 1.27.4) | 30092686 | `ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89` | `cas-standin/cas/ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89` | NO | no |
|  |  |  |  |  |  |  | note: Full digest completed by W3-D-5 (3:53 PM ET, 7774a73c). Distinct from historical rehearsal 12bf3f5c… and canonical 223b3805…. Canonical remains the box blob. Venue bytes are on J; fetch-proven on J by W3-D-5; not on this box. |
| teavm-venue-core-0.14.1-c1.jar | teavm | venue (byte-identical to rehearsal) | 3006675 | `1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63` | `cas-standin/cas/1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63` | yes (same blob as rehearsal) | no |
| teavm-venue-classlib-0.14.1-c1.jar | teavm | venue (byte-identical to rehearsal) | 17731323 | `b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62` | `cas-standin/cas/b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62` | yes (same blob as rehearsal) | no |
| teavm-venue-tools-core-0.14.1-c1.jar | teavm | venue (byte-identical to rehearsal) | 68350 | `b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e` | `cas-standin/cas/b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e` | yes (same blob as rehearsal) | no |

## Stand-in action keys

These are local stand-in ids (`sha256` of a `standin-v1` body). They are not W1-B / §3.3 `build_keys` action keys.

| sister | kind | stand-in action key | ac path |
|---|---|---|---|
| endive | rehearsal | `f028a1a161d17ef29c150e6b154174ec73adce4ab34ed8b31a69a04a9d5bd526` | `cas-standin/ac/f028a1a161d17ef29c150e6b154174ec73adce4ab34ed8b31a69a04a9d5bd526` |
| wasm-cpython | rehearsal | `055499467911f3b42bfaa1ea03a77015375af58a7c10470947610ed89c96bd25` | `cas-standin/ac/055499467911f3b42bfaa1ea03a77015375af58a7c10470947610ed89c96bd25` |
| glojure | rehearsal | `75d06869401bf3b85f9bb43624b961a94165f9126f46cc42fc0d1e1e189d266b` | `cas-standin/ac/75d06869401bf3b85f9bb43624b961a94165f9126f46cc42fc0d1e1e189d266b` |
| glojure | canonical / reproducible rehearsal | `404754ab1450d14e90b2e7a7a70fbb0bc9d95b0d816bc5e958ada67996b3bd78` | `cas-standin/ac/404754ab1450d14e90b2e7a7a70fbb0bc9d95b0d816bc5e958ada67996b3bd78` |
| teavm | rehearsal | `eb5b5ebfd07d132b0cc01757d1bbc43fa49158cbb1d8f080d42be7594438f680` | `cas-standin/ac/eb5b5ebfd07d132b0cc01757d1bbc43fa49158cbb1d8f080d42be7594438f680` |
| endive | venue | `6934717898891baa287f6d9a615155b1b3bb8b7788548ab96c30ba77b9bf14cd` | `cas-standin/ac/6934717898891baa287f6d9a615155b1b3bb8b7788548ab96c30ba77b9bf14cd` |
| wasm-cpython | venue | `d8f582af6223fd94c8799237b9541a8383104f026aeec35e01acc841d012713a` | `cas-standin/ac/d8f582af6223fd94c8799237b9541a8383104f026aeec35e01acc841d012713a` |
| teavm | venue (same output digest as rehearsal) | `000a160d7fb476733702dd2b4f8c3d6b4ad73cac39f12509dbda75009f1f8968` | `cas-standin/ac/000a160d7fb476733702dd2b4f8c3d6b4ad73cac39f12509dbda75009f1f8968` |
| glojure | venue | `aab877573d90b632f10e4090f952d9e36997b15b98b29417f368252161e4023a` | `cas-standin/ac/aab877573d90b632f10e4090f952d9e36997b15b98b29417f368252161e4023a` |

## Venue fetch-proof (W3-D-5)

JOB W3-D-5 PASS on J (coordinator 3:53 PM ET, `toby/coordinator-updates` @ `7774a73c29652edfdd7533e7487416bced9795f9`). WALL-SEC 0; LOAD-START `1.14 0.59 0.29` → LOAD-END `1.14 0.59 0.29`. All three distinct venue digests above (endive, glojure, wasm CPython) were copied into `cas/<sha256>` on J, fetched by digest into a clean dir, DIGEST-MATCH, and smoked. TeaVM jars were already byte-identical to the rehearsal blobs and fetch-proven earlier. Venue bytes were not copied onto this box and are not in git.
