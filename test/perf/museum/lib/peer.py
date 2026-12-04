#!/usr/bin/env python3
"""peer.py MODE PORTFILE FILE — the museum's loopback peer (127.0.0.1, port 0 = any; the port is written to PORTFILE).

sink:   accept one connection, write every byte received to FILE until the probe closes, exit 0.
source: accept one connection, send FILE's bytes, close, exit 0.
Gives up after 900 s with no connection (exit 3), so a probe that dies never leaves a listener behind."""
import socket
import sys

def main(mode, portfile, path):
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    s.listen(1)
    s.settimeout(900)
    with open(portfile + ".tmp", "w") as f:
        f.write(str(s.getsockname()[1]))
    import os
    os.replace(portfile + ".tmp", portfile)
    try:
        c, _ = s.accept()
    except socket.timeout:
        sys.exit(3)
    c.settimeout(900)
    if mode == "sink":
        with open(path, "wb") as f:
            while True:
                d = c.recv(1 << 16)
                if not d:
                    break
                f.write(d)
    else:
        with open(path, "rb") as f:
            c.sendall(f.read())
        c.shutdown(socket.SHUT_WR)
        while c.recv(1 << 16):
            pass
    c.close()
    s.close()

if __name__ == "__main__":
    main(*sys.argv[1:4])
