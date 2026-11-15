# fixture stand-in for vs/wasm-threads/tests/run.py: the two shapes the real file defines rows in
L99_ROWS = [
    ("fx-mesh-ok-row", "C6", "mesh_ok", 2, r"v=(.*)$", "1",
     "a table row names its program in the third field", "pass", ()),
]

@test("fx-mesh-x-row", "C", "fail")
def t_fx_x(fx):
    """a decorated row names its program in a quoted string of its body"""
    rc, got, wall, so, se = mesh_line(fx, "mesh_x", 2, r"v=(.*)", timeout=60)
    return (got == "1", "x", {})
