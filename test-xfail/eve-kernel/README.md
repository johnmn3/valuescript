# eve-kernel — L22 red-first tests

Implements the L22 plan §2 C7 (gap EVK-6): the four shapes VS's block reader
cannot read back, whoever wrote them (eve's `doc/network-atoms/ADAPTERS.md` §5, measured 2026-10-17 on the
`eve-network-atoms-impl` branch; `vs/test-hosts/workerd/broker_sim_test.py` A4b pins the same four against the
real broker in workerd).

## Where they are now: `vs/test/vs/`

The reader was the kernel's block tier (`program_runtime.vs` `pm_serve` / `pm_bexc`). It was not fixed there: work EM6
made `eve.net.codec` VS's reader — `vs.net.remote-atom` fetches a value's
blocks by key and decodes them whole — and deleted the block tier. Each file is one shape and one program (a reader's
fault ended its program, so the shapes could not share one). They pass on main's landed builder with EM6's libraries
(the status table below), so EM6 moved them into the suite, `vs/test/vs/`, under the same names; this README stays as
their record.

```
bin/vs test 'shape_(map|list|vector|int64)_test'                                # from vs/: the four alone
VALUESCRIPT_PATH=<builder> bin/vs test 'shape_(map|list|vector|int64)_test'
```

## The files

Each file holds eve's write of its shape (`eve.net.atom/snapshot` on babashka)
and VS's (`vs.net.remote-atom/reset!` through a stand-in), served to a fresh reader
by a broker and object-store stand-in. For the three nested shapes the two writers' root blobs and blocks are the same
bytes (each file pins it), so one read covers both.

| file                   | shape                     | expected                                                                                                                                                                                                                                         |
| ---------------------- | ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `shape_map_test.vs`    | a vector holding a map    | `{:v [{:x nil}]}`                                                                                                                                                                                                                                |
| `shape_list_test.vs`   | a vector holding a list   | `{:v [(1 2)]}`                                                                                                                                                                                                                                   |
| `shape_vector_test.vs` | a vector holding a vector | `{:v [[1]]}`                                                                                                                                                                                                                                     |
| `shape_int64_test.vs`  | an integer past 32 bits   | `{:big 4294967296}` — no writer stored it before EM6 (both snapshots refused a long past int32); the snapshot's tag 7 stores it now (eve.net.snapshot, WIRE.md §7): the file holds eve's write of it and writes VS's, held to the same root blob |

## Status

| builder                                                                                                                         | map    | list   | vector | int64  |
| ------------------------------------------------------------------------------------------------------------------------------- | ------ | ------ | ------ | ------ |
| main's committed `valuescript.wasm` (`f1a2454`), 2026-10-17 9:36 PM ET                                                          | WALLED | WALLED | WALLED | WALLED |
| L20 `cf2703b`, BAKE A′'s gen-2 (`cf5d5a29dca2c2a7…`), 9:37 PM ET                                                                | WALLED | WALLED | WALLED | WALLED |
| main's landed builder `3b2cf694` (healthy landing `824e5af`, kernel `10c5b316`), 2026-10-18 12:16 AM ET                         | WALLED | WALLED | WALLED | WALLED |
| main's committed builder `4fdc2474` at `281b20e73` with main's libraries, 2026-10-19 8:55 PM ET (EM6 §1)                        | WALLED | WALLED | WALLED | WALLED |
| the same builder with EM6's libraries (the reader is eve.net.codec; the int64 file holding eve's write), 2026-10-19 10:15 PM ET | PASS   | PASS   | PASS   | PASS   |

The three nested shapes wall on ADAPTERS.md §5's fault: the reader asks the block tier for a block whose "key" is
eight slab addresses (`block 70b74105d0b84105… is not resident`, main; `50896105308a6105…`, gen-2) — a slot read from
the wrong memory. The integer walls at the write: `snapshot: a long outside int32 is not serializable: 4294967296`.
