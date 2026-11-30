// The miniature Go leg's program (W4-C): links the miniature's Go dep (minihttp, net/http) into a
// GOOS=wasip1 module, so the leg has a built wasm module for Layer-2 proof (build_proof) and for the
// build-twice determinism gate. The library's own export data (minihttp.a) is the §3.3 native record.
package main

import (
	"net/http"

	"example.com/mini/minihttp"
)

func main() {
	http.HandleFunc("/ping", minihttp.Ping)
	_ = http.ListenAndServe(":8080", nil)
}
