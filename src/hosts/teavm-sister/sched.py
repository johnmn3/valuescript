"""sched — the TeaVM sister's scheduler and its socket import group (vs.net), for sister.py.

A TeaVM wasm-gc image hands its whole event queue to the host: EventQueue.offer(event, time) is the import
teavmAsync.offer(instance, fn, time) -> id and EventQueue.kill(id) is teavmAsync.kill(id) (fork core
org/teavm/runtime/EventQueue.java, EventQueueGenerator). Every fiber switch rides it: Thread.start offers the new fiber,
Thread.sleep offers its wake at now+ms, Object.wait(ms) its timeout, a monitor hand-off its resume. So the host IS the
scheduler, and this file is a real one: events run in time order (ties in offer order), a killed event never runs, and
an idle queue blocks in select() on the sockets fibers wait on, until the next timer is due.

vs.net is the image's socket capability, a named import group of i32/i64 functions (CLAUDE.md, "Host capabilities"):
sockets are non-blocking here; a fiber that would block registers its parked event with watch(fd, mode, event), and
the event is made due when select() says the socket is ready. Bytes cross 8 to an i64 (rword/sword); names cross a
byte at a time (nameByte). Errors are negative errno values; -11 is EAGAIN (would block)."""

import errno
import heapq
import itertools
import select
import socket
import time

FOREVER = 9.0e15           # an event offered at or past this is parked until something makes it due
EAGAIN = -errno.EAGAIN


def now_ms():
    return time.time() * 1000.0


class Scheduler:
    def __init__(self):
        self.heap = []                     # (time, seq, id)
        self.events = {}                   # id -> [time, inst, fn]
        self.ids = itertools.count(1)
        self.seq = itertools.count()
        self.watches = {}                  # (fd, mode) -> event id
        self.ran = 0

    # ── teavmAsync ──
    def offer(self, inst, fn, t):
        i = next(self.ids)
        self.events[i] = [t, inst, fn]
        heapq.heappush(self.heap, (t, next(self.seq), i))
        return i

    def kill(self, i):
        self.events.pop(i, None)
        for k in [k for k, v in self.watches.items() if v == i]:
            del self.watches[k]
        return 0

    def make_due(self, i):
        e = self.events.get(i)
        if e is not None:
            e[0] = now_ms()
            heapq.heappush(self.heap, (e[0], next(self.seq), i))

    def pending(self):
        return len(self.events)

    # ── the loop ──
    def run(self, run_offer, net=None, until=None):
        """run due events until none is left, or only parked ones with nothing that can make them due, or until()
        says stop; -> the number of events left (parked)"""
        while self.events:
            if until is not None and until():
                break
            t, _, i = self.heap[0] if self.heap else (None, None, None)
            if t is None:
                break
            e = self.events.get(i)
            if e is None or e[0] != t:          # killed, or rescheduled (a newer heap entry holds it)
                heapq.heappop(self.heap)
                continue
            n = now_ms()
            if t <= n:
                heapq.heappop(self.heap)
                del self.events[i]
                self.ran += 1
                run_offer(e[1], e[2])
                continue
            wait = None if t >= FOREVER else (t - n) / 1000.0
            if net is not None and self.watches:
                net.select(self, wait)
            elif wait is None:
                break                            # every fiber parked and nothing can wake one: the program is idle
            else:
                time.sleep(wait)
        return len(self.events)


class Net:
    """the vs.net group: fd -> socket, per-fd receive and send buffers"""

    def __init__(self):
        self.socks = {}
        self.rbuf = {}
        self.sbuf = {}
        self.name = bytearray()
        self.fds = itertools.count(3)

    def _err(self, e):
        return -(e.errno or errno.EIO)

    def _take_name(self):
        s = self.name.decode("utf-8")
        del self.name[:]
        return s

    def _new(self, s):
        s.setblocking(False)
        fd = next(self.fds)
        self.socks[fd] = s
        self.rbuf[fd] = b""
        self.sbuf[fd] = bytearray()
        return fd

    def select(self, sch, wait):
        rd, wr = [], []
        by = {}
        for (fd, mode), ev in list(sch.watches.items()):
            s = self.socks.get(fd)
            if s is None:                        # closed under a waiter: wake it, its next call reports the error
                del sch.watches[(fd, mode)]
                sch.make_due(ev)
                continue
            (rd if mode == 1 else wr).append(s)
            by[(s.fileno(), mode)] = (fd, ev)
        if not rd and not wr:
            return
        r, wl, _ = select.select(rd, wr, [], wait)
        for s, mode in [(x, 1) for x in r] + [(x, 2) for x in wl]:
            fd, ev = by[(s.fileno(), mode)]
            sch.watches.pop((fd, mode), None)
            sch.make_due(ev)

    def imports(self, sch):
        st = self

        def name_byte(b):
            st.name.append(b & 0xFF)

        def listen(port, backlog):
            host = st._take_name()
            try:
                fam = socket.AF_INET6 if ":" in host else socket.AF_INET
                s = socket.socket(fam, socket.SOCK_STREAM)
                s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                s.bind((host or "0.0.0.0", port))
                s.listen(max(backlog, 1))
            except OSError as e:
                return st._err(e)
            return st._new(s)

        def local_port(fd):
            s = st.socks.get(fd)
            return s.getsockname()[1] if s else -errno.EBADF

        def accept(fd):
            s = st.socks.get(fd)
            if s is None:
                return -errno.EBADF
            try:
                c, _ = s.accept()
            except BlockingIOError:
                return EAGAIN
            except OSError as e:
                return st._err(e)
            c.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            return st._new(c)

        def connect(port):
            host = st._take_name()
            try:
                info = socket.getaddrinfo(host or "127.0.0.1", port, type=socket.SOCK_STREAM)[0]
                s = socket.socket(info[0], socket.SOCK_STREAM)
            except OSError as e:
                return st._err(e)
            fd = st._new(s)
            r = s.connect_ex(info[4])
            if r not in (0, errno.EINPROGRESS, errno.EWOULDBLOCK):
                st.close(fd)
                return -r
            return fd

        def connect_result(fd):
            s = st.socks.get(fd)
            if s is None:
                return -errno.EBADF
            r = s.getsockopt(socket.SOL_SOCKET, socket.SO_ERROR)
            return -r if r else 0

        def recv(fd, mx):
            s = st.socks.get(fd)
            if s is None:
                return -errno.EBADF
            try:
                b = s.recv(max(1, mx))
            except BlockingIOError:
                return EAGAIN
            except OSError as e:
                return st._err(e)
            st.rbuf[fd] = b
            return len(b)

        def rword(fd, i):
            b = st.rbuf.get(fd, b"")[i:i + 8]
            return int.from_bytes(b.ljust(8, b"\0"), "little", signed=True)

        def sword(fd, w, n):
            st.sbuf[fd] += (w & 0xFFFFFFFFFFFFFFFF).to_bytes(8, "little")[:n]

        def send(fd):
            s = st.socks.get(fd)
            if s is None:
                return -errno.EBADF
            buf = st.sbuf[fd]
            if not buf:
                return 0
            try:
                n = s.send(buf)
            except BlockingIOError:
                return EAGAIN
            except OSError as e:
                return st._err(e)
            del buf[:n]
            return len(buf)               # bytes still queued

        def shutdown(fd, how):
            s = st.socks.get(fd)
            try:
                s.shutdown(how)
            except (OSError, AttributeError):
                pass
            return 0

        def watch(fd, mode, ev):
            sch.watches[(fd, mode)] = ev
            return 0

        def strerror_len(code):
            st.name = bytearray(__import__("os").strerror(-code if code < 0 else code).encode())
            return len(st.name)

        def name_at(i):
            return st.name[i] if i < len(st.name) else 0

        return {"nameByte": name_byte, "listen": listen, "localPort": local_port, "accept": accept,
                "connect": connect, "connectResult": connect_result, "recv": recv, "rword": rword, "sword": sword,
                "send": send, "shutdown": shutdown, "close": st.close, "watch": watch,
                "strerrorLen": strerror_len, "nameAt": name_at}

    def close(self, fd):
        s = self.socks.pop(fd, None)
        self.rbuf.pop(fd, None)
        self.sbuf.pop(fd, None)
        if s is not None:
            try:
                s.close()
            except OSError:
                pass
        return 0
