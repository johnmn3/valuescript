(ns vs.cap
  "vs.cap — the capability registry (wasi-capability-mapping IMPL-PLAN §1.1,
   frozen at W0-B of the Bazel build-out). One registry: every capability
   protocol registers here, and the tools (census, world synthesis, lockfile)
   read this namespace, never source text.")

(def capabilities
  "name (string, WASI interface) -> descriptor. The single source of truth;
   every protocol below registers here. Tools (census, world synthesis,
   lockfile) read this, never source text."
  {"wasi:io/error"        {:package "wasi:io"        :status :standard :since "0.2.0"}
   "wasi:io/streams"      {:package "wasi:io"        :status :standard :since "0.2.0" :p3 :absorbed}
   "wasi:io/poll"         {:package "wasi:io"        :status :standard :since "0.2.0" :p3 :absorbed}
   "wasi:clocks/wall-clock"      {:package "wasi:clocks" :status :standard :since "0.2.0"}
   "wasi:clocks/monotonic-clock" {:package "wasi:clocks" :status :standard :since "0.2.0"}
   "wasi:random/random"          {:package "wasi:random" :status :standard :since "0.2.0"}
   "wasi:random/insecure"        {:package "wasi:random" :status :standard :since "0.2.0"}
   "wasi:random/insecure-seed"   {:package "wasi:random" :status :standard :since "0.2.0"}
   "wasi:filesystem/types"       {:package "wasi:filesystem" :status :standard :since "0.2.0"}
   "wasi:filesystem/preopens"    {:package "wasi:filesystem" :status :standard :since "0.2.0"}
   "wasi:sockets/network"            {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/instance-network"   {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/tcp"                {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/tcp-create-socket"  {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/udp"                {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/udp-create-socket"  {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/ip-name-lookup"     {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:cli/environment"  {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/exit"         {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/stdin"        {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/stdout"       {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/stderr"       {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-input"  {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-output" {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-stdin"  {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-stdout" {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-stderr" {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:http/types"           {:package "wasi:http" :status :standard :since "0.2.0"}
   "wasi:http/outgoing-handler" {:package "wasi:http" :status :standard :since "0.2.0"}
   "wasi:http/incoming-handler" {:package "wasi:http" :status :standard :since "0.2.0" :direction :export}
   ;; provisional (Phase 1–2 proposals; protocol shapes may move with the WIT)
   "wasi:keyvalue/store"  {:status :provisional}
   "wasi:messaging/messaging" {:status :provisional}
   "wasi:runtime-config/store" {:status :provisional}
   ;; extensions (MAPPING.md §6)
   "vsx:eval"    {:status :extension}
   "vsx:threads" {:status :extension}
   "vsx:host"    {:status :extension}})
