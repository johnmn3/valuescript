// The polyglot fixture in Go: shapes.wit's `api` interface, behind wit-bindgen's Go bindings (`wit-bindgen go`),
// built by tinygo for wasm-unknown.
package export_vs_shapes_api

import (
	"fmt"
	"strconv"
	"strings"

	witTypes "go.bytecodealliance.org/pkg/wit/types"
	api "wit_component/vs_shapes_api"
)

func Upper(s string) string    { return strings.ToUpper(s) }
func CountBytes(s string) uint32 { return uint32(len(s)) }
func Sum(xs []int32) int64 {
	var t int64
	for _, x := range xs {
		t += int64(x)
	}
	return t
}
func Range(n uint32) []uint32 {
	r := make([]uint32, n)
	for i := range r {
		r[i] = uint32(i)
	}
	return r
}
func Midpoint(a, b api.Point) api.Point { return api.Point{X: (a.X + b.X) / 2, Y: (a.Y + b.Y) / 2} }
func Greet(p api.Person) string {
	return fmt.Sprintf("%s (%d) [%s]", p.Name, p.Age, strings.Join(p.Tags, ","))
}
func People(n uint32) []api.Person {
	r := make([]api.Person, n)
	for i := uint32(0); i < n; i++ {
		tags := make([]string, i)
		for j := uint32(0); j < i; j++ {
			tags[j] = "t" + strconv.Itoa(int(j))
		}
		r[i] = api.Person{Name: "p" + strconv.Itoa(int(i)), Age: 20 + i, Tags: tags}
	}
	return r
}
func Area(s api.Shape) float64 {
	switch s.Tag() {
	case api.Shape_Circle:
		r := float64(s.Circle())
		return 3 * r * r
	case api.Shape_Rect:
		p := s.Rect()
		return p.X * p.Y
	}
	return 0
}
func Grow(s api.Shape, k float32) api.Shape {
	switch s.Tag() {
	case api.Shape_Circle:
		return api.MakeShapeCircle(s.Circle() * k)
	case api.Shape_Rect:
		p := s.Rect()
		return api.MakeShapeRect(api.Point{X: p.X * float64(k), Y: p.Y * float64(k)})
	}
	return api.MakeShapeEmpty()
}
func NextColor(c api.Color) api.Color     { return (c + 1) % 3 }
func Toggle(p, f api.Perms) api.Perms     { return p ^ f }
func Find(xs []string, needle string) witTypes.Option[uint32] {
	for i, x := range xs {
		if x == needle {
			return witTypes.Some[uint32](uint32(i))
		}
	}
	return witTypes.None[uint32]()
}
func Nickname(name string) witTypes.Option[string] {
	if len(name) > 3 {
		return witTypes.Some[string](name[:3])
	}
	return witTypes.None[string]()
}
func ParseU8(s string) witTypes.Result[uint8, string] {
	v, err := strconv.ParseUint(s, 10, 8)
	if err != nil {
		return witTypes.Err[uint8, string](s + ": invalid u8")
	}
	return witTypes.Ok[uint8, string](uint8(v))
}
func Check(s string) witTypes.Result[witTypes.Unit, string] {
	if s == "" {
		return witTypes.Err[witTypes.Unit, string]("empty")
	}
	return witTypes.Ok[witTypes.Unit, string](witTypes.Unit{})
}
func Swap(t witTypes.Tuple2[string, uint64]) (uint64, string) { return t.F1, t.F0 }
func Fib(n uint32) uint64 {
	var a, b uint64 = 0, 1
	for i := uint32(0); i < n; i++ {
		a, b = b, a+b
	}
	return a
}
func Negate(x int64) int64 { return -x }
func RevChars(s string) []rune {
	r := []rune(s)
	for i, j := 0, len(r)-1; i < j; i, j = i+1, j-1 {
		r[i], r[j] = r[j], r[i]
	}
	return r
}
func Describe(a uint8, b int8, c uint16, d int16, e uint32, f int32, g uint64, h int64, i float32, j float64, k bool, l rune) string {
	return fmt.Sprintf("%d %d %d %d %d %d %d %d %g %g %t U+%04X", a, b, c, d, e, f, g, h, i, j, k, l)
}
func Spill(a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q uint32) uint32 {
	return a + b + c + d + e + f + g + h + i + j + k + l + m + n + o + p + q
}

func MaybeLen(s witTypes.Option[string]) uint32 {
	if s.Tag() == witTypes.OptionSome {
		return uint32(len(s.Some()))
	}
	return 0
}
func UnwrapOr(r witTypes.Result[uint32, string], fallback uint32) uint32 {
	if r.Tag() == witTypes.ResultOk {
		return r.Ok()
	}
	return fallback
}
func TotalArea(shapes []api.Shape) float64 {
	t := 0.0
	for _, s := range shapes {
		t += Area(s)
	}
	return t
}
func CountTrue(xs []bool) uint32 {
	k := uint32(0)
	for _, b := range xs {
		if b {
			k++
		}
	}
	return k
}
