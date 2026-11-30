// A glj unit that touches wasi:sockets/tcp: accepts one connection on a preopened listener (fd 3).
package main

import (
	"fmt"
	"net"
	"os"
)

func main() {
	l, err := net.FileListener(os.NewFile(3, "listener"))
	if err != nil {
		fmt.Println("listen:", err)
		return
	}
	c, err := l.Accept()
	fmt.Println("accept:", c, err)
}
