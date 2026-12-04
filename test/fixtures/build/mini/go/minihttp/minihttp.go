// Miniature Go dep (IMPL-PLAN §4.2): net/http.
package minihttp

import "net/http"

func Ping(w http.ResponseWriter, r *http.Request) {
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte("ok"))
}
