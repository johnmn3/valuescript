// W4-C finding fixture (IMPL-PLAN §3.6 fixture law, §4.1 negative gates): a package importing os/exec.
// The Go Layer-1 tagger must report os/exec as a FINDING naming the package and this import site, and the
// target's inferred set must hold nothing derived from it. fmt is a normal capability row beside it.
package execer

import (
	"fmt"
	"os/exec"
)

func Run(name string) error {
	out, err := exec.Command(name).Output()
	fmt.Println(string(out))
	return err
}
