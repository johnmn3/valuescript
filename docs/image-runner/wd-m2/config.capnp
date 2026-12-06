using Workerd = import "/workerd/workerd.capnp";
const config :Workerd.Config = (
  services = [ (name = "main", worker = .w) ],
  sockets = [ (name = "http", address = "127.0.0.1:18933", http = (), service = "main") ],
);
const w :Workerd.Worker = (
  modules = [
    (name = "worker.mjs", esModule = embed "worker.mjs"),
    (name = "./interp.mjs", esModule = embed "interp.mjs"),
    (name = "./vsi.mjs", esModule = embed "vsi.mjs"),
    (name = "./modinv.wasm", wasm = embed "modinv.wasm"),
    (name = "./modinv.vsi", data = embed "modinv.vsi"),
  ],
  compatibilityDate = "2026-11-01",
  durableObjectNamespaces = [ (className = "BenchDO", uniqueKey = "bench-do") ],
  durableObjectStorage = (inMemory = void),
  bindings = [ (name = "DO", durableObjectNamespace = "BenchDO") ],
);
