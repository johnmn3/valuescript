## :vs host row

| root | public 4a92129 | pin 67fbb79 |
|---|---|---|
| `adapters/slab-io/vs/src` | pos 1 | pos 2 |
| `adapters/http/vs/src` | pos 2 | pos 3 |
| `adapters/http-server/vs/src` | pos 3 | pos 4 |
| `adapters/core/vs/src` | pos 4 | pos 5 |
| `adapters/completion/clojure/src` | pos 5 | pos 6 |
| `adapters/slab/heap/src` | pos 6 | pos 7 |
| `adapters/region/vs/src` | pos 7 | pos 8 |
| `adapters/encoding/vs/src` | pos 8 | pos 9 |
| `adapters/int32/vs/src` | pos 9 | pos 10 |
| `adapters/codec/byte-array/src` | pos 10 | pos 11 |
| `adapters/process/vs/src` | pos 11 | pos 12 |
| `adapters/coll/protocols/src` | pos 12 | pos 13 |
| `adapters/types/vs/src` | pos 13 | pos 14 |
| `adapters/crypto/vs/src` | pos 14 | pos 15 |
| `adapters/thread/vs/src` | pos 15 | pos 17 |
| `adapters/journal-file/unsupported/src` | pos 16 | pos 18 |
| `apps/network-atoms/src` | absent | pos 1 |
| `adapters/crypto/portable/src` | absent | pos 16 |

## per root: files identical / changed / added / removed (public -> pin)

| root | identical | changed | added | removed | lines + | lines - |
|---|---:|---:|---:|---:|---:|---:|
| `src` | 26 | 35 | 33 | 47 | 16191 | 14414 |
| `apps/network-atoms/src` | 0 | 0 | 15 | 0 | 3252 | 0 |
| `adapters/slab-io/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/http/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/http-server/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/core/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/completion/clojure/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/slab/heap/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/region/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/encoding/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/int32/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/codec/byte-array/src` | 0 | 1 | 0 | 0 | 16 | 4 |
| `adapters/process/vs/src` | 0 | 1 | 0 | 0 | 39 | 4 |
| `adapters/coll/protocols/src` | 0 | 1 | 0 | 0 | 61 | 23 |
| `adapters/types/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/crypto/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/crypto/portable/src` | 1 | 0 | 11 | 0 | 1413 | 0 |
| `adapters/thread/vs/src` | 1 | 0 | 0 | 0 | 0 | 0 |
| `adapters/journal-file/unsupported/src` | 1 | 0 | 0 | 0 | 0 | 0 |

### `src`

- CHANGED `eve/alpha.cljc` (+2 / -2)
- CHANGED `eve/array.cljc` (+67 / -159)
- CHANGED `eve/atom.cljc` (+391 / -32)
- CHANGED `eve/dataset.cljc` (+36 / -23)
- CHANGED `eve/dataset/argops.cljc` (+2 / -2)
- CHANGED `eve/dataset/functional.cljc` (+3 / -1)
- CHANGED `eve/deftype.cljc` (+36 / -17)
- CHANGED `eve/deftype/array.cljc` (+2 / -2)
- CHANGED `eve/deftype/macros.cljc` (+75 / -23)
- CHANGED `eve/deftype/registry.cljc` (+68 / -8)
- CHANGED `eve/deftype/value_buffer.cljc` (+2 / -2)
- CHANGED `eve/deftype_proto/alloc.cljc` (+295 / -11)
- CHANGED `eve/deftype_proto/data.cljc` (+43 / -5)
- CHANGED `eve/deftype_proto/macros.cljc` (+287 / -13)
- CHANGED `eve/deftype_proto/macros/registry.cljc` (+7 / -2)
- CHANGED `eve/deftype_proto/proto_map.cljc` (+40 / -0)
- CHANGED `eve/deftype_proto/serialize.cljc` (+50 / -3)
- CHANGED `eve/deftype_proto/sio.cljc` (+223 / -5)
- CHANGED `eve/deftype_proto/vocab.cljc` (+85 / -27)
- CHANGED `eve/digest.cljc` (+27 / -0)
- CHANGED `eve/list.cljc` (+21 / -8)
- CHANGED `eve/map.cljc` (+96 / -31)
- CHANGED `eve/mem.cljc` (+71 / -6)
- CHANGED `eve/obj/impl.cljc` (+11 / -17)
- CHANGED `eve/retire.cljc` (+3 / -0)
- CHANGED `eve/rseq.cljc` (+2 / -2)
- CHANGED `eve/set.cljc` (+61 / -15)
- CHANGED `eve/sorted.cljc` (+10 / -9)
- CHANGED `eve/stm.cljc` (+59 / -33)
- CHANGED `eve/tally.cljc` (+180 / -5)
- CHANGED `eve/tensor.cljc` (+3 / -3)
- CHANGED `eve/thread.cljc` (+7 / -4)
- CHANGED `eve/thread/cell.cljc` (+4 / -3)
- CHANGED `eve/thread/future.cljc` (+11 / -4)
- CHANGED `eve/vec.cljc` (+4 / -3)
- ADDED `eve/clock.cljc` (8 lines)
- ADDED `eve/compare.cljc` (61 lines)
- ADDED `eve/dataset/batch.cljc` (251 lines)
- ADDED `eve/deftype_proto/emission.cljc` (111 lines)
- ADDED `eve/deftype_proto/type_io.cljc` (63 lines)
- ADDED `eve/edn.cljc` (60 lines)
- ADDED `eve/flat.cljc` (94 lines)
- ADDED `eve/flat/build.cljc` (693 lines)
- ADDED `eve/flat/check.cljc` (811 lines)
- ADDED `eve/flat/chunk.cljc` (3262 lines)
- ADDED `eve/flat/column.cljc` (835 lines)
- ADDED `eve/flat/container.cljc` (383 lines)
- ADDED `eve/flat/contract.cljc` (181 lines)
- ADDED `eve/flat/freeze.cljc` (683 lines)
- ADDED `eve/flat/image.cljc` (751 lines)
- ADDED `eve/flat/io.cljc` (310 lines)
- ADDED `eve/flat/place.cljc` (523 lines)
- ADDED `eve/flat/sio.cljc` (181 lines)
- ADDED `eve/flat/sister.cljc` (431 lines)
- ADDED `eve/flat/source.cljc` (26 lines)
- ADDED `eve/flat/stream.cljc` (896 lines)
- ADDED `eve/flat/transfer.cljc` (659 lines)
- ADDED `eve/flat/transit.cljc` (108 lines)
- ADDED `eve/hamt_batch.cljc` (43 lines)
- ADDED `eve/map_entry.cljc` (64 lines)
- ADDED `eve/math.cljc` (19 lines)
- ADDED `eve/numeric.cljc` (1714 lines)
- ADDED `eve/protocol.cljc` (51 lines)
- ADDED `eve/record.cljc` (336 lines)
- ADDED `eve/record_context.cljc` (5 lines)
- ADDED `eve/type.cljc` (39 lines)
- ADDED `eve/type_readers.cljc` (162 lines)
- ADDED `eve/uuid.cljc` (93 lines)
- REMOVED `eve/aegis/ballot.cljc` (120 lines)
- REMOVED `eve/aegis/claims.cljc` (596 lines)
- REMOVED `eve/aegis/clsag.cljc` (152 lines)
- REMOVED `eve/aegis/commit.cljc` (45 lines)
- REMOVED `eve/aegis/h2c.cljc` (112 lines)
- REMOVED `eve/aegis/hpke.cljc` (117 lines)
- REMOVED `eve/aegis/merkle.cljc` (298 lines)
- REMOVED `eve/aegis/regions.cljc` (246 lines)
- REMOVED `eve/aegis/rsabssa.cljc` (187 lines)
- REMOVED `eve/aegis/session.cljc` (34 lines)
- REMOVED `eve/deftype/int_map.cljc` (921 lines)
- REMOVED `eve/deftype/rb_tree.cljc` (580 lines)
- REMOVED `eve/net/aes.cljc` (76 lines)
- REMOVED `eve/net/atom.cljc` (476 lines)
- REMOVED `eve/net/bignum.cljc` (245 lines)
- REMOVED `eve/net/bigops.cljc` (61 lines)
- REMOVED `eve/net/blobs.cljc` (120 lines)
- REMOVED `eve/net/broker.cljc` (266 lines)
- REMOVED `eve/net/broker_disk.cljc` (31 lines)
- REMOVED `eve/net/codec.cljc` (1097 lines)
- REMOVED `eve/net/crypto.cljc` (63 lines)
- REMOVED `eve/net/ed25519.cljc` (309 lines)
- REMOVED `eve/net/edwards.cljc` (133 lines)
- REMOVED `eve/net/ell2.cljc` (122 lines)
- REMOVED `eve/net/gateway.cljc` (277 lines)
- REMOVED `eve/net/gcm.cljc` (58 lines)
- REMOVED `eve/net/graft.cljc` (63 lines)
- REMOVED `eve/net/pages.cljc` (461 lines)
- REMOVED `eve/net/platform.cljc` (15 lines)
- REMOVED `eve/net/portable_crypto.cljc` (58 lines)
- REMOVED `eve/net/presign.cljc` (23 lines)
- REMOVED `eve/net/run.cljc` (69 lines)
- REMOVED `eve/net/sha256.cljc` (76 lines)
- REMOVED `eve/net/sha512.cljc` (100 lines)
- REMOVED `eve/net/snapshot.cljc` (140 lines)
- REMOVED `eve/net/store.cljc` (79 lines)
- REMOVED `eve/net/wire.cljc` (101 lines)
- REMOVED `eve/net/xxh3.cljc` (175 lines)
- REMOVED `eve/rrb_vector.cljc` (120 lines)
- REMOVED `eve/rrb_vector/interop.cljc` (23 lines)
- REMOVED `eve/rrb_vector/macros.cljc` (35 lines)
- REMOVED `eve/rrb_vector/nodes.cljc` (266 lines)
- REMOVED `eve/rrb_vector/protocols.cljc` (16 lines)
- REMOVED `eve/rrb_vector/rrbt.cljc` (1443 lines)
- REMOVED `eve/rrb_vector/transients.cljc` (196 lines)
- REMOVED `eve/rrb_vector/trees.cljc` (190 lines)
- REMOVED `eve/shared_atom.cljs` (3543 lines)

### `apps/network-atoms/src`

- ADDED `eve/net/atom.cljc` (448 lines)
- ADDED `eve/net/blobs.cljc` (120 lines)
- ADDED `eve/net/broker.cljc` (266 lines)
- ADDED `eve/net/broker_disk.cljc` (31 lines)
- ADDED `eve/net/codec.cljc` (1109 lines)
- ADDED `eve/net/crypto.cljc` (63 lines)
- ADDED `eve/net/gateway.cljc` (275 lines)
- ADDED `eve/net/graft.cljc` (63 lines)
- ADDED `eve/net/pages.cljc` (461 lines)
- ADDED `eve/net/platform.cljc` (15 lines)
- ADDED `eve/net/presign.cljc` (23 lines)
- ADDED `eve/net/run.cljc` (69 lines)
- ADDED `eve/net/snapshot.cljc` (129 lines)
- ADDED `eve/net/store.cljc` (79 lines)
- ADDED `eve/net/wire.cljc` (101 lines)

### `adapters/codec/byte-array/src`

- CHANGED `eve/codec.cljc` (+16 / -4)

### `adapters/process/vs/src`

- CHANGED `eve/process.vs` (+39 / -4)

### `adapters/coll/protocols/src`

- CHANGED `eve/core.clj` (+61 / -23)

### `adapters/crypto/portable/src`

- ADDED `eve/net/aes.cljc` (76 lines)
- ADDED `eve/net/bignum.cljc` (245 lines)
- ADDED `eve/net/bigops.cljc` (61 lines)
- ADDED `eve/net/ed25519.cljc` (309 lines)
- ADDED `eve/net/edwards.cljc` (133 lines)
- ADDED `eve/net/ell2.cljc` (122 lines)
- ADDED `eve/net/gcm.cljc` (58 lines)
- ADDED `eve/net/portable_crypto.cljc` (58 lines)
- ADDED `eve/net/sha256.cljc` (76 lines)
- ADDED `eve/net/sha512.cljc` (100 lines)
- ADDED `eve/net/xxh3.cljc` (175 lines)

