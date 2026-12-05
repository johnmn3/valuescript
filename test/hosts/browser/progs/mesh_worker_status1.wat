;; test/hosts/browser/progs/mesh_worker_status1.wat — a stand-in for a thread-transformed module whose worker loop returns status 1 (the globals image main published does not match this module),
;; for threads_test.py's failure-path check of the browser mesh (mesh.vs step 6). It exports the mesh protocol's entry
;; points over the page's shared memory: the workers' stamps and vs_thread_init do nothing, `_start` (main) waits on a
;; word no thread ever notifies, so only the worker's end can end the run. Its sidecar is the driver's.
(module
  (import "env" "memory" (memory 1 16 shared))
  (func (export "vs_mesh_set_worker_id") (param i32))
  (func (export "vs_thread_init") (param i32))
  (func (export "vs_worker_loop") (param i32 i32) (result i32)
    i32.const 1)
  (func (export "_start")
    (drop (memory.atomic.wait32 (i32.const 0) (i32.const 0) (i64.const -1))))
  (func (export "vs_mesh_shutdown")))
