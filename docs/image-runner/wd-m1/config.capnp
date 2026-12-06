using Workerd = import "/workerd/workerd.capnp";
const config :Workerd.Config = (
  services = [ (name = "main", worker = .w) ],
  sockets = [ (name = "http", address = "127.0.0.1:18932", http = (), service = "main") ],
);
const w :Workerd.Worker = (
  modules = [
    (name = "worker.mjs", esModule = embed "worker.mjs"),
    (name = "./setup.mjs", esModule = embed "setup.mjs"),
    (name = "./aot.wasm", wasm = embed "aot.wasm"),
    (name = "./reg.wasm", wasm = embed "reg.wasm"),
    (name = "./clo.wasm", wasm = embed "clo.wasm"),
  ],
  compatibilityDate = "2026-11-01",
  durableObjectNamespaces = [ (className = "BenchDO", uniqueKey = "bench-do") ],
  durableObjectStorage = (inMemory = void),
  bindings = [ (name = "DO", durableObjectNamespace = "BenchDO") ],
);
