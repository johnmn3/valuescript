"""region — the eve.region / eve.journal / eve.body / eve.process import groups of a TeaVM body, served by the Python
embedder (the one-thread binding of docs/clojure-runtime/multi-bodied/TOPOLOGY.md: one shared region, one fixed table
of region ops per isolate, the pump the embedding program's).

The region is Route 2's layout (multi-bodied/route2-teavm/region-table.mjs, read line by line): a 4 KiB header (magic
'EEV2' at 0, the directory lock at 4, the entry count at 8, the force lock at 12, the force generation at 16, the next
slot at 20), 120 directory entries of 128 bytes (state, dirty, length f64, base f64, capacity f64, name at +40), a slot
table, then 16 MiB slots. A window's base never moves. One thread: every op is a plain load or store on the buffer (the
one-thread binding's D-T8 — load, store and CAS are trivially coherent); a wait whose word differs answers 1, one that
would block answers 2 (timed out) at once — a one-thread seat never blocks (D-T2)."""

import json
import os
import struct

HEADER_BYTES = 4096
ENTRY_BYTES = 128
MAX_ENTRIES = 120
SLOT_BYTES = 16 * 2 ** 20
SLOT_TABLE = HEADER_BYTES + MAX_ENTRIES * ENTRY_BYTES
MAGIC = 0x32564545


def reserve_for(name):
    if name.endswith(".slab6"):
        return 2 * 2 ** 30
    if any(name.endswith(".slab%d" % k) for k in range(6)):
        return 256 * 2 ** 20
    return SLOT_BYTES


class Region:
    def __init__(self, total_bytes, reserve=reserve_for, buf=None):
        self.buf = buf if buf is not None else bytearray(total_bytes)
        self.mv = memoryview(self.buf)
        struct.pack_into("<i", self.buf, 0, MAGIC)
        slots = total_bytes // SLOT_BYTES
        self.data_base = -(-(SLOT_TABLE + 4 * slots) // SLOT_BYTES) * SLOT_BYTES
        self.total_slots = (total_bytes - self.data_base) // SLOT_BYTES
        self.reserve = reserve
        self.seen = {"gen": -1, "dir": None, "windows": {}}

    # words
    def i32(self, off):
        return struct.unpack_from("<i", self.buf, off)[0]

    def set_i32(self, off, v):
        struct.pack_into("<i", self.buf, off, ((v + 2 ** 31) % 2 ** 32) - 2 ** 31)

    def i64(self, off):
        return struct.unpack_from("<q", self.buf, off)[0]

    def set_i64(self, off, v):
        struct.pack_into("<q", self.buf, off, ((v + 2 ** 63) % 2 ** 64) - 2 ** 63)

    def f64(self, off):
        return struct.unpack_from("<d", self.buf, off)[0]

    def set_f64(self, off, v):
        struct.pack_into("<d", self.buf, off, float(v))

    # the directory
    def entry(self, i):
        return HEADER_BYTES + i * ENTRY_BYTES

    def count(self):
        return self.i32(8)

    def name_at(self, i):
        e = self.entry(i) + 40
        raw = bytes(self.buf[e:e + 63])
        return raw.split(b"\0", 1)[0].decode("utf-8")

    def find(self, name):
        for i in range(self.count()):
            if self.name_at(i) == name:
                return i
        return -1

    def open(self, name, size):
        nb = name.encode("utf-8")
        if len(nb) > 63:
            raise ValueError("region: name too long: " + name)
        i = self.find(name)
        if i < 0:
            i = self.count()
            if i >= MAX_ENTRIES:
                raise ValueError("region: directory full")
            cap = max(1, -(-max(self.reserve(name), size) // SLOT_BYTES)) * SLOT_BYTES
            slot = self.i32(20)
            n = cap // SLOT_BYTES
            if slot + n > self.total_slots:
                raise ValueError("region: common memory exhausted: window %s needs %d slots, %d left"
                                 % (name, n, self.total_slots - slot))
            for k in range(n):
                self.set_i32(SLOT_TABLE + 4 * (slot + k), i + 1)
            self.set_i32(20, slot + n)
            e = self.entry(i)
            self.buf[e + 40:e + 40 + len(nb)] = nb
            self.set_f64(e + 8, size)
            self.set_f64(e + 16, self.data_base + slot * SLOT_BYTES)
            self.set_f64(e + 24, cap)
            self.set_i32(e + 4, 1)
            self.set_i32(e, 2)
            self.set_i32(8, i + 1)
        elif size > self.f64(self.entry(i) + 8):
            if size > self.f64(self.entry(i) + 24):
                raise ValueError("region: window %s asked for %d bytes, past its reservation" % (name, size))
            self.set_f64(self.entry(i) + 8, size)
            self.set_i32(self.entry(i) + 4, 1)
        e = self.entry(i)
        return int(self.f64(e + 16)), int(self.f64(e + 8))

    def state_of(self, name):
        i = self.find(name)
        return -1 if i < 0 else self.i32(self.entry(i))

    def touch(self, pos):
        if pos < self.data_base:
            return
        owner = self.i32(SLOT_TABLE + 4 * ((pos - self.data_base) // SLOT_BYTES))
        if owner > 0:
            self.set_i32(self.entry(owner - 1) + 4, 1)

    def force(self, snap):
        n = self.count()
        if not any(self.i32(self.entry(i) + 4) == 1 for i in range(n)):
            return 0
        os.makedirs(snap, exist_ok=True)
        cur = self.i32(16)
        mf = os.path.join(snap, "manifest.json")
        if self.seen["gen"] != cur or self.seen["dir"] != snap:
            prev = json.load(open(mf))["windows"] if os.path.exists(mf) else {}
            self.seen = {"gen": cur, "dir": snap, "windows": prev}
        prev = self.seen["windows"]
        gen = cur + 1
        windows, fresh = {}, []
        for i in range(n):
            nm = self.name_at(i)
            e = self.entry(i)
            ln = int(self.f64(e + 8))
            dirty = self.i32(e + 4) == 1
            self.set_i32(e + 4, 0)
            had = prev.get(nm)
            if dirty or not had or had["len"] != ln:
                f = nm.replace("/", "__") + ".g%d" % gen
                base = int(self.f64(e + 16))
                with open(os.path.join(snap, f), "wb") as fh:
                    fh.write(self.mv[base:base + ln])
                    fh.flush()
                    os.fsync(fh.fileno())
                fresh.append(f)
                windows[nm] = {"file": f, "len": ln}
            else:
                windows[nm] = had
        if fresh:
            tmp = mf + ".tmp"
            with open(tmp, "w") as fh:
                fh.write(json.dumps({"gen": gen, "windows": windows}))
                fh.flush()
                os.fsync(fh.fileno())
            os.rename(tmp, mf)
            live = set(w["file"] for w in windows.values())
            for w in prev.values():
                if w["file"] not in live:
                    try:
                        os.unlink(os.path.join(snap, w["file"]))
                    except FileNotFoundError:
                        pass
            self.set_i32(16, gen)
            self.seen = {"gen": gen, "dir": snap, "windows": windows}
        return len(fresh)


def region_imports(reg, snap, body_text=""):
    """-> {module: {name: python fn}} for eve.region, eve.journal, eve.body (types are the image's; the embedder
    reads them from the import declarations)"""
    st = {"name": bytearray(), "last_len": 0, "jname": bytearray(), "jfd": {}, "jpath": {}, "jlock": {}, "jnext": 1}

    def nm():
        return st["name"].decode("utf-8")

    def r_open(reserve):
        try:
            base, ln = reg.open(nm(), int(reserve))
            st["last_len"] = ln
            return base
        except ValueError as e:
            print("[eve.region] open refused:", e, flush=True)
            st["last_len"] = 0
            return -1

    def cas32(off, exp, rep):
        old = reg.i32(off)
        if old == ((exp + 2 ** 31) % 2 ** 32) - 2 ** 31:
            reg.set_i32(off, rep)
        reg.touch(off)
        return old

    def add32(off, v):
        old = reg.i32(off)
        reg.set_i32(off, old + v)
        reg.touch(off)
        return old

    def xchg32(off, v):
        old = reg.i32(off)
        reg.set_i32(off, v)
        reg.touch(off)
        return old

    def store32(off, v):
        reg.set_i32(off, v)
        reg.touch(off)

    def store64(off, v):
        reg.set_i64(off, v)
        reg.touch(off)

    def cas64(off, exp, rep):
        old = reg.i64(off)
        if old == exp:
            reg.set_i64(off, rep)
        reg.touch(off)
        return old

    def add64(off, v):
        old = reg.i64(off)
        reg.set_i64(off, old + v)
        reg.touch(off)
        return old

    def wait32(off, exp, timeout_ms):
        return 1 if reg.i32(off) != exp else 2

    def j_open():
        p = st["jname"].decode("utf-8")
        os.makedirs(os.path.dirname(p) or ".", exist_ok=True)
        fd = os.open(p, os.O_RDWR | os.O_CREAT | os.O_APPEND, 0o644)
        i = st["jnext"]
        st["jnext"] += 1
        st["jfd"][i] = fd
        st["jpath"][i] = p
        return i

    def j_lock(i):
        p = st["jpath"][i] + ".lock"
        st["jlock"][i] = os.open(p, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644)

    def j_unlock(i):
        fd = st["jlock"].pop(i, None)
        if fd is not None:
            os.close(fd)
            try:
                os.unlink(st["jpath"][i] + ".lock")
            except FileNotFoundError:
                pass

    def j_read_at(i, pos):
        b = os.pread(st["jfd"][i], 1, pos)
        return b[0] if b else -1

    def j_write_at(i, pos, v):
        # the journal's fd is O_APPEND (Node's 'a+'): a positioned write lands at the end, as fs.writeSync's does there
        os.pwrite(st["jfd"][i], bytes([v & 255]), pos)

    body = body_text.encode("utf-8")
    return {
        "eve.region": {
            "name_reset": lambda: st.update(name=bytearray()),
            "name_byte": lambda b: st["name"].append(b & 255) if len(st["name"]) < 63 else None,
            "open": r_open,
            "open_length": lambda: st["last_len"],
            "state": lambda: reg.state_of(nm()),
            "force": lambda: reg.force(snap),
            "i32_load": reg.i32,
            "i32_store": store32,
            "i32_cas": cas32,
            "i32_add": add32,
            "i32_exchange": xchg32,
            "i64_load": reg.i64,
            "i64_store": store64,
            "i64_cas": cas64,
            "i64_add": add64,
            "i32_wait": wait32,
            "i32_notify": lambda off, n: 0,
        },
        "eve.journal": {
            "name_reset": lambda: st.update(jname=bytearray()),
            "name_byte": lambda b: st["jname"].append(b & 255) if len(st["jname"]) < 255 else None,
            "open": j_open,
            "lock": j_lock,
            "unlock": j_unlock,
            "size": lambda i: os.fstat(st["jfd"][i]).st_size,
            "read_at": j_read_at,
            "write_at": j_write_at,
            "truncate": lambda i: os.ftruncate(st["jfd"][i], 0),
            "force": lambda i: os.fsync(st["jfd"][i]),
            "close": lambda i: (os.close(st["jfd"].pop(i)), None)[1],
        },
        "eve.body": {
            "len": lambda: len(body),
            "byte_at": lambda i: body[i] if 0 <= i < len(body) else 0,
        },
    }


def process_imports():
    st = {"name": bytearray(), "entropy": b""}

    def pushed():
        return st["name"].decode("utf-8")

    def create_excl():
        try:
            os.close(os.open(pushed(), os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644))
            return 1
        except FileExistsError:
            return 0
        except OSError:
            return -1

    def mkdirs():
        try:
            os.makedirs(pushed(), exist_ok=True)
            return 1
        except OSError:
            return -1

    def stdin_byte():
        b = os.read(0, 1)
        return b[0] if b else -1

    return {"eve.process": {
        "name_reset": lambda: st.update(name=bytearray()),
        "name_byte": lambda b: st["name"].append(b & 255) if len(st["name"]) < 4096 else None,
        "file_exists": lambda: 1 if os.path.exists(pushed()) else 0,
        "file_create_exclusive": create_excl,
        "file_mkdirs": mkdirs,
        "entropy_fill": lambda n: st.update(entropy=os.urandom(n)),
        "entropy_byte_at": lambda i: st["entropy"][i],
        "stdin_byte": stdin_byte,
    }}


# ── file-backed windows: the process binding's shared Eve memory ─────────────────────────────────────────────────────

import ctypes  # noqa: E402
import mmap as _mmap  # noqa: E402

_libc = ctypes.CDLL(None, use_errno=True)
_libc.mmap.restype = ctypes.c_void_p
_libc.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_long]


class FileRegion(Region):
    """Route 2's directory and addressing, with every window a MAP_SHARED mapping of the file its name names under
    `root` (<root>/mb/prog-0001.slab0 for the window "mb/prog-0001.slab0") — the files eve's other seats map (VS's
    vs.eve-disk under vs-eve-host, eve's JVM, Node, bb). A window maps its whole reservation, past the file's end, so
    a page another process grows into appears without a remap (vs-eve-host's rule); a file only grows (ftruncate up,
    never down). Header words (the directory) stay this process's own: the directory is this body's map of names to
    windows, not shared state. Process binding: another process writes these pages concurrently, and this host's
    i32/i64 read-modify-writes are NOT atomic (Python has no CAS on mapped memory) — sound only while the mailbox's
    turn-taking keeps one writer at a time (named; the one-thread binding removes it)."""

    def __init__(self, root, total_bytes=64 * 2 ** 30):
        self.root = root
        slots = total_bytes // SLOT_BYTES
        data_base = -(-(SLOT_TABLE + 4 * slots) // SLOT_BYTES) * SLOT_BYTES
        Region.__init__(self, data_base, reserve_for, buf=bytearray(data_base))
        self.data_base = data_base
        self.total_slots = slots - data_base // SLOT_BYTES
        self.windows = {}   # entry index -> (base, view, fd, cap)

    def _win(self, off):
        owner = struct.unpack_from("<i", self.buf, SLOT_TABLE + 4 * ((off - self.data_base) // SLOT_BYTES))[0]
        base, view, fd, cap = self.windows[owner - 1]
        return view, off - base

    def i32(self, off):
        if off < self.data_base:
            return Region.i32(self, off)
        v, o = self._win(off)
        return struct.unpack_from("<i", v, o)[0]

    def set_i32(self, off, val):
        if off < self.data_base:
            return Region.set_i32(self, off, val)
        v, o = self._win(off)
        struct.pack_into("<i", v, o, ((val + 2 ** 31) % 2 ** 32) - 2 ** 31)

    def i64(self, off):
        if off < self.data_base:
            return Region.i64(self, off)
        v, o = self._win(off)
        return struct.unpack_from("<q", v, o)[0]

    def set_i64(self, off, val):
        if off < self.data_base:
            return Region.set_i64(self, off, val)
        v, o = self._win(off)
        struct.pack_into("<q", v, o, ((val + 2 ** 63) % 2 ** 64) - 2 ** 63)

    def open(self, name, size):
        path = os.path.join(self.root, name)
        exists = os.path.exists(path)
        fsize = os.path.getsize(path) if exists else 0
        base, ln = Region.open(self, name, max(size, fsize))
        i = self.find(name)
        if i not in self.windows:
            os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
            fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o644)
            cap = int(self.f64(self.entry(i) + 24))
            addr = _libc.mmap(None, cap, _mmap.PROT_READ | _mmap.PROT_WRITE, _mmap.MAP_SHARED, fd, 0)
            if addr in (None, ctypes.c_void_p(-1).value):
                raise ValueError("region: mmap of %s failed (errno %d)" % (path, ctypes.get_errno()))
            view = memoryview((ctypes.c_char * cap).from_address(addr)).cast("B")
            self.windows[i] = (base, view, fd, cap)
        fd = self.windows[i][2]
        if os.fstat(fd).st_size < ln:
            os.ftruncate(fd, ln)
        return base, ln

    def state_of(self, name):
        st = Region.state_of(self, name)
        if st < 0 and os.path.exists(os.path.join(self.root, name)):
            return 2   # a file another seat made: the window exists (place-token!'s join)
        return st

    def force(self, snap):
        for _, (base, view, fd, cap) in self.windows.items():
            os.fsync(fd)
        return 0
