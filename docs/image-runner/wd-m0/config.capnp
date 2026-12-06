using Workerd = import "/workerd/workerd.capnp";
const config :Workerd.Config = (
  services = [ (name = "main", worker = .w) ],
  sockets = [ (name = "http", address = "127.0.0.1:18931", http = (), service = "main") ],
);
const w :Workerd.Worker = (
  modules = [
    (name = "worker.mjs", esModule = embed "worker.mjs"),
    (name = "./t.wasm", wasm = embed "t.wasm"),
    (name = "./t.bin", data = embed "t.bin"),
  ],
  compatibilityDate = "2026-11-01",
  durableObjectNamespaces = [ (className = "ProbeDO", uniqueKey = "probe-do") ],
  durableObjectStorage = (inMemory = void),
  bindings = [ (name = "DO", durableObjectNamespace = "ProbeDO") ],
);
