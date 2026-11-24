# eve patches (stream 6, item 3)

Base: SeniorCareMarket/eve `38e6da6` (the local clone's HEAD on 2026-11-23). Apply with `git apply` from the eve root.
Not committed to the eve repository from this lane: the lane's repositories are valuescript and atom.broker.

## 0001-lpy-wasi-host-row.diff

basilisp on CPython for WASI: the :lpy-wasi host row (region, journal lock, crypto, process from adapters/*/vshost)

CPython for WASI (CPython 3.13.18's own Tools/wasm/wasi.py, wasi-sdk 24) has no ctypes, mmap, fcntl or zlib and
starts no thread (measured: import / Thread.start in python.wasm). So eve's :lpy row cannot load there: the region is
ctypes + mmap, the journal lock fcntl, its CRC zlib, crypto imports ctypes for libcrypto, and the domain heartbeat is a
threading.Timer-style thread. Four adapters, each the python one with that dependency moved:

- region/vshost: a file region is the HOST's — each operation one vs.host bridge frame on fd 1
  (ESC _ vshost [rid,"region",verb,...] ESC \), its answer one JSON line on fd 0; the host (valuescript
  hosts/lpy/lpy_host.py) makes it on its own MAP_SHARED mapping with libatomic and futex, the calls region/ctypes makes
  in-process. Real atomics on the shared files, so a WASI seat sits in the same domain as every other seat. The heap
  region is in-module (one thread). host-op! is public for the journal.
- journal-file/vshost: binascii.crc32 for zlib.crc32 (the same CRC); the lock is the host's lockf on the path.
- crypto/vshost: the python adapter's own no-libcrypto fallback (portable AES / Ed25519), without the ctypes import.
- process/vshost: start-timer! is the one thread's — due calls run in sleep-ms! (where a one-thread seat waits) and
  run-due-timers!.

hosts.edn :lpy-wasi = :lpy with those four. MEASURED 2026-11-23 ET: (persistent-atom-domain <dir>/mb/prog-0001),
lookup-or-create-mmap-atom!, swap! conj, deref -> an Eve FlatVec, on basilisp 0.5.1 / python.wasm under
lpy_host.py: rc 0, 15.9 s (native :lpy, the same probe: rc 0).
