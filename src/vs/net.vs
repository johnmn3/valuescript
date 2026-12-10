(ns vs.net
  "vs.net — sockets (L15 C25, gap G7; VSv1's vs.net.*) over the host bridge's net family (vs.host, L18 C1). Each call is
   one `net` op the host makes as one platform call (the wasmtime bridge's socket, the native host's vs-bridge-net.h; Node
   serves no `net`, `.host-unserved`); a handle is the host's.

   (listen port) (listen host port)   {:handle h :port p} — port 0 takes any
   (accept h)                         the handle of the next connection listener h takes (blocks)
   (connect host port)                a connection's handle; a refusal throws
   (read h max)                       up to max bytes of UTF-8 text (blocks until some arrive); nil at end of input
   (write h text)                     writes UTF-8 text; the number of bytes written
   (close h)                          closes a connection or a listener

   Where no host serves the family (the stock wasmtime CLI, `vs test`) every call throws `no host serves op family
   :net` — loudly, by name (vs/docs/architecture.md §Host capabilities)." {:vs/lang true}
  (:refer-clojure :exclude [read])
  (:require [vs.host :as host]))

(defn listen
  "listens on `port` (0: any) at `host` (default 127.0.0.1): {:handle h :port p}"
  ([port] (host/net-listen port))
  ([h port] (host/net-listen h port)))

(defn accept
  "the handle of the next connection listener `h` takes (blocks)"
  [h]
  (host/net-accept h))

(defn connect
  "connects to `h` `port`: the connection's handle; a refusal throws"
  [h port]
  (host/net-connect h port))

(defn read
  "up to `max` bytes of UTF-8 text from connection `h` (blocks until some arrive); nil at end of input"
  [h max]
  (host/net-read h max :text))

(defn write
  "writes the UTF-8 text `text` to connection `h`: the number of bytes written"
  [h text]
  (host/net-write h text :text))

(defn close
  "closes connection or listener `h`"
  [h]
  (host/net-close h))
