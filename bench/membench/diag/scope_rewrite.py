#!/usr/bin/env python3
"""scope_rewrite.py — the S1 SPIKE: "a scope per form", done to a program's SOURCE with the kernel rows that exist today,
so its payoff can be measured on the shipped pair before the emitter lowers it (L24, `docs/port-gap-closure/lanes/
L24-scope-atoms.md` S1: "hand-written probes with explicit (rt-unit-begin) / (rt-unit-end m) wrapped around nested forms").
This automates those probes over the unchanged benchmark programs. It is the LOWERING, not the program: every program's
algorithm, data and output stay what the port wrote.

What a unit is: `(vs.core/rt-unit-begin)` opens a scope atom on the thread (tally.vs tally_scope_open; the scope logs every
block allocated while open); `(vs.core/rt-unit-end u)` tosses it (every logged block no holder took is freed — L24 §1, I-1).
A value that must survive the toss is handed across through a MAILBOX atom: `(reset! mb v)` inside the unit makes the atom
a holder of v; after the toss `(deref mb)` keeps v into the now-open parent scope (tally_deref → tally_scope_keep) and
`(reset! mb nil)` drops the atom's hold. That is the "keep into the parent scope" L24 §2 names, spelled with atoms —
exactly the operator's "locals swapped into that atom … the return is like derefing".

The forms given a scope (the rules of L24 §2, where this spelling can express them):
  T1 a `defn` / `defn-` / `fn` BODY (every arity) — unless the body has a fn-level recur or a try (left as written);
  T2 a `loop` — one unit PER ITERATION: the body runs in a unit, each `recur` hands its args across through one mailbox
     per loop binding and ends the unit first, every exit value goes through the loop's result mailbox;
  T3 a `dotimes` / `doseq` / `while` body (value discarded: no mailbox);
  T4 a top-level form that is not a def (its value is discarded by `vs run`).
Not touched: `#(…)` reader fns, `def` inits themselves (their loops / fns inside are), macros, quoted forms.

Overheads that are THIS SPELLING's, not L24's: a mailbox write + read per crossing, loop locals that travel through
atoms (boxed, so a loop counter's arithmetic goes through the boxed path), a sentinel test per binding per iteration.
Walls therefore read slow; peaks read what per-form reclamation gives.

  scope_rewrite.py --in <workloads dir> --out <mirror dir> [--rows a,b,…] [--only T1,T2,T3,T4]
writes <out>/<row>/vs/<file>.vs for every VS port and a `rewrite-log.txt` (what was wrapped, what bailed and why).
"""
import argparse, os, sys

# ───────────────────────────── a reader that keeps the text of every atom ─────────────────────────────
class Atom:
    __slots__ = ("t",)
    def __init__(self, t): self.t = t
    def __repr__(self): return self.t
class Seq:
    __slots__ = ("o", "items", "c")
    def __init__(self, o, items, c): self.o, self.items, self.c = o, items, c
    def __repr__(self): return self.o + " ".join(map(repr, self.items)) + self.c
class Prefix:   # ' ` ~ ~@ @ ^meta #' #_
    __slots__ = ("p", "x")
    def __init__(self, p, x): self.p, self.x = p, x
    def __repr__(self): return self.p + repr(self.x)

CLOSE = {"(": ")", "[": "]", "{": "}", "#{": "}", "#(": ")"}
DELIMS = set("()[]{}\"; \t\n\r,")

def read_all(src):
    i, n, out = 0, len(src), []
    def skip_ws():
        nonlocal i
        while i < n:
            c = src[i]
            if c in " \t\n\r,": i += 1
            elif c == ";":
                while i < n and src[i] != "\n": i += 1
            else: break
    def read():
        nonlocal i
        skip_ws()
        if i >= n: return None
        c = src[i]
        if c in "([{":
            o = c; i += 1; items = []
            while True:
                skip_ws()
                if i >= n: raise SyntaxError("unterminated " + o)
                if src[i] == CLOSE[o]: i += 1; return Seq(o, items, CLOSE[o])
                x = read()
                if x is not None: items.append(x)
        if c == "#":
            if src.startswith("#{", i): i += 2; items = []
            elif src.startswith("#(", i): i += 2; items = []
            elif src.startswith("#_", i):
                i += 2; read(); return None   # discard
            elif src.startswith("#'", i): i += 2; return Prefix("#'", read())
            elif src.startswith('#"', i):
                j = i + 2
                while src[j] != '"':
                    if src[j] == "\\": j += 1
                    j += 1
                t = src[i:j + 1]; i = j + 1; return Atom(t)
            else:   # #inst, #uuid, other tagged literals: tag + form
                j = i + 1
                while j < n and src[j] not in DELIMS: j += 1
                tag = src[i:j]; i = j; return Prefix(tag + " ", read())
            o = src[i - 2:i]
            while True:
                skip_ws()
                if i >= n: raise SyntaxError("unterminated " + o)
                if src[i] == CLOSE[o]: i += 1; return Seq(o, items, CLOSE[o])
                x = read()
                if x is not None: items.append(x)
        if c == '"':
            j = i + 1
            while src[j] != '"':
                if src[j] == "\\": j += 1
                j += 1
            t = src[i:j + 1]; i = j + 1; return Atom(t)
        if c == "\\":   # char literal
            j = i + 1
            if j < n and src[j] in "()[]{}": j += 1
            else:
                while j < n and src[j] not in DELIMS: j += 1
                if j == i + 1: j += 1
            t = src[i:j]; i = j; return Atom(t)
        if c in "'`@^":
            i += 1; return Prefix(c, read())
        if c == "~":
            if src.startswith("~@", i): i += 2; return Prefix("~@", read())
            i += 1; return Prefix("~", read())
        if c in ")]}": raise SyntaxError("unexpected " + c + " at " + str(i))
        j = i
        while j < n and src[j] not in DELIMS: j += 1
        t = src[i:j]; i = j; return Atom(t)
    while True:
        x = read()
        if x is None:
            skip_ws()
            if i >= n: break
            continue
        out.append(x)
    return out

def pr(x, indent=0):
    """pretty-ish print: top-level forms one per blank line; inner lists broken when long"""
    s = repr(x)
    if len(s) <= 100 or not isinstance(x, Seq): return s
    pad = " " * (indent + 2)
    parts = [pr(it, indent + 2) for it in x.items]
    if x.o in ("(", "#(") and parts:
        head = parts[0]
        return x.o + head + ("\n" + pad).join([""] + parts[1:]) + x.c
    return x.o + ("\n" + pad).join(parts) + x.c

# ───────────────────────────── helpers ─────────────────────────────
def sym(name): return Atom(name)
def is_sym(x, *names): return isinstance(x, Atom) and x.t in names
def lst(*items): return Seq("(", list(items), ")")
def vec(*items): return Seq("[", list(items), "]")
def head(x): return x.items[0].t if isinstance(x, Seq) and x.o == "(" and x.items and isinstance(x.items[0], Atom) else None

UNIT_BEGIN = "vs.core/rt-unit-begin"; UNIT_END = "vs.core/rt-unit-end"; SENTINEL = ":mbx--sentinel"
DEF_HEADS = {"ns", "def", "defn", "defn-", "defmacro", "declare", "defonce", "defrecord", "deftype", "defprotocol",
             "extend-protocol", "extend-type", "comment", "defmulti", "defmethod", "require", "import", "use"}
TAIL_FORMS = {"if", "when", "when-not", "do", "let", "let*", "cond", "if-let", "when-let", "case"}

class Rewriter:
    def __init__(self, only):
        self.only = only; self.n_mb = 0; self.defs = []; self.log = []
    def mailbox(self, what):
        self.n_mb += 1; name = f"mbx-{self.n_mb}-{what}"
        self.defs.append(lst(sym("def"), sym(name), lst(sym("atom"), sym("nil"))))
        return name
    def unit_sym(self): return sym("mbx-u")

    # does body (a list of forms) contain a recur that targets the fn/loop enclosing it (not a nested loop / fn)?
    def has_target_recur(self, forms):
        for f in forms:
            if self._target_recur(f): return True
        return False
    def _target_recur(self, x):
        if isinstance(x, Prefix): return False if x.p in ("'", "`") else self._target_recur(x.x)
        if not isinstance(x, Seq): return False
        h = head(x)
        if h == "recur": return True
        if h in ("loop", "fn", "fn*", "defn", "defn-", "letfn", "dotimes", "doseq", "while") or x.o == "#(": return False
        return any(self._target_recur(it) for it in x.items)
    def has_form(self, forms, *heads):
        for f in forms:
            if self._has(f, heads): return True
        return False
    def _has(self, x, heads):
        if isinstance(x, Prefix): return self._has(x.x, heads)
        if not isinstance(x, Seq): return False
        if head(x) in heads: return True
        return any(self._has(it, heads) for it in x.items)

    # ── the general walk: rewrite loops / fns / dotimes found anywhere inside x ──
    def rw(self, x):
        if isinstance(x, Prefix):
            return x if x.p in ("'", "`") else Prefix(x.p, self.rw(x.x))
        if not isinstance(x, Seq): return x
        if x.o == "#(": return x
        h = head(x)
        if h == "loop" and "T2" in self.only: return self.rw_loop(x)
        if h in ("fn", "fn*") and "T1" in self.only: return self.rw_fn(x, 1)
        if h in ("dotimes", "doseq", "while") and "T3" in self.only: return self.rw_dotimes(x)
        if h in ("quote",): return x
        return Seq(x.o, [self.rw(it) for it in x.items], x.c)

    # ── T1: a fn body per arity → a unit with a mailbox for the value ──
    def wrap_body(self, body, mb):
        u = self.unit_sym()
        inner = body[0] if len(body) == 1 else lst(sym("do"), *body)
        return [lst(sym("let"), vec(u, lst(sym(UNIT_BEGIN))),
                    lst(sym("reset!"), sym(mb), inner),
                    lst(sym(UNIT_END), u),
                    lst(sym("let"), vec(sym("mbx-r"), lst(sym("deref"), sym(mb))), lst(sym("reset!"), sym(mb), sym("nil")), sym("mbx-r")))]
    def rw_fn(self, x, i0):
        """x = (fn name? [params] body…) | (fn name? ([params] body…)+)  — i0: index after the head"""
        items = list(x.items); i = i0
        name = None
        if i < len(items) and isinstance(items[i], Atom) and not items[i].t.startswith(":") and not items[i].t.startswith('"'):
            name = items[i].t; i += 1
        if i < len(items) and isinstance(items[i], Atom) and items[i].t.startswith('"'): i += 1   # docstring
        if i < len(items) and isinstance(items[i], Seq) and items[i].o == "{": i += 1               # attr map
        if i >= len(items): return x
        what = (name or "fn").replace("/", "_")
        if isinstance(items[i], Seq) and items[i].o == "[":
            params, body = items[i], items[i + 1:]
            if self.has_target_recur(body) or self.has_form(body, "try"):
                self.log.append(f"  T1 skip {what}: fn-level recur or try");
                return Seq(x.o, items[:i + 1] + [self.rw(b) for b in body], x.c)
            mb = self.mailbox(what); self.log.append(f"  T1 wrap {what} ({mb})")
            return Seq(x.o, items[:i + 1] + self.wrap_body([self.rw(b) for b in body], mb), x.c)
        # multi-arity
        arities = items[i:]
        if not all(isinstance(a, Seq) and a.o == "(" for a in arities): return x
        if any(self.has_target_recur(a.items[1:]) or self.has_form(a.items[1:], "try") for a in arities):
            self.log.append(f"  T1 skip {what}: fn-level recur or try (multi-arity)")
            return Seq(x.o, items[:i] + [Seq(a.o, [a.items[0]] + [self.rw(b) for b in a.items[1:]], a.c) for a in arities], x.c)
        mb = self.mailbox(what); self.log.append(f"  T1 wrap {what} ({mb}, {len(arities)} arities)")
        return Seq(x.o, items[:i] + [Seq(a.o, [a.items[0]] + self.wrap_body([self.rw(b) for b in a.items[1:]], mb), a.c) for a in arities], x.c)

    # ── T3: dotimes / doseq / while: a unit around the body, no value ──
    def rw_dotimes(self, x):
        h = head(x); items = x.items
        if h == "while":
            test, body = items[1], items[2:]
        else:
            if not (isinstance(items[1], Seq) and items[1].o == "["): return Seq(x.o, [self.rw(i) for i in items], x.c)
            test, body = Seq("[", [self.rw(i) for i in items[1].items], "]"), items[2:]
        if self.has_target_recur(body):
            self.log.append(f"  T3 skip {h}: recur in body"); return Seq(x.o, [items[0], test] + [self.rw(b) for b in body], x.c)
        u = self.unit_sym(); self.log.append(f"  T3 wrap {h}")
        unit = lst(sym("let"), vec(u, lst(sym(UNIT_BEGIN))), *[self.rw(b) for b in body], lst(sym(UNIT_END), u))
        return Seq(x.o, [items[0], self.rw(test) if h == "while" else test, unit], x.c)

    # ── T2: a loop: a unit per iteration, recur args and the exit value through mailboxes ──
    def rw_loop(self, x):
        items = x.items
        if len(items) < 2 or not (isinstance(items[1], Seq) and items[1].o == "["): return Seq(x.o, [self.rw(i) for i in items], x.c)
        binds = items[1].items
        names = binds[0::2]; inits = binds[1::2]
        if len(binds) % 2 or not all(isinstance(nm, Atom) and not nm.t.startswith(":") for nm in names):
            self.log.append("  T2 skip loop: destructuring binding"); return Seq(x.o, [items[0], Seq("[", [self.rw(b) for b in binds], "]")] + [self.rw(b) for b in items[2:]], x.c)
        body = items[2:]
        if self.has_form(body, "try"):
            self.log.append("  T2 skip loop: try in body"); return Seq(x.o, [items[0], Seq("[", [self.rw(b) for b in binds], "]")] + [self.rw(b) for b in body], x.c)
        L = {"mbs": [self.mailbox("loop-" + nm.t.replace("'", "q").replace("/", "_")) for nm in names], "res": self.mailbox("loop-result"),
             "u": self.unit_sym(), "n": len(names), "ok": True}
        new_body = [self.rw(b) for b in body[:-1]] + [self.rw_tail(body[-1], L)]
        if not L["ok"]:
            self.log.append("  T2 skip loop: unsupported tail form " + L.get("why", ""));
            return Seq(x.o, [items[0], Seq("[", [self.rw(b) for b in binds], "]")] + [self.rw(b) for b in body], x.c)
        head_binds = [L["u"], lst(sym(UNIT_BEGIN))]
        for nm, mb in zip(names, L["mbs"]):
            head_binds += [nm, lst(sym("if"), lst(sym("identical?"), nm, sym(SENTINEL)), lst(sym("deref"), sym(mb)), nm)]
        self.log.append(f"  T2 wrap loop [{' '.join(nm.t for nm in names)}]")
        new_binds = []
        for nm, init in zip(names, inits): new_binds += [nm, self.rw(init)]
        return Seq(x.o, [items[0], Seq("[", new_binds, "]"), lst(sym("let"), Seq("[", head_binds, "]"), *new_body)], x.c)

    def exit_value(self, v, L):
        """v (already rewritten) is an exit value of loop L: hand it across, clear the loop's mailboxes, end the unit"""
        steps = [lst(sym("reset!"), sym(L["res"]), v)]
        steps += [lst(sym("reset!"), sym(mb), sym("nil")) for mb in L["mbs"]]
        steps += [lst(sym(UNIT_END), L["u"]),
                  lst(sym("let"), vec(sym("mbx-r"), lst(sym("deref"), sym(L["res"]))), lst(sym("reset!"), sym(L["res"]), sym("nil")), sym("mbx-r"))]
        return lst(sym("do"), *steps)
    def rw_tail(self, x, L):
        """x is in tail position of loop L's body"""
        if isinstance(x, Seq) and x.o == "(" and x.items:
            h = head(x); it = x.items
            if h == "recur":
                args = it[1:]
                if len(args) != L["n"]: L["ok"] = False; L["why"] = "recur arity"; return x
                steps = [lst(sym("reset!"), sym(mb), self.rw(a)) for mb, a in zip(L["mbs"], args)]
                steps += [lst(sym(UNIT_END), L["u"]), lst(sym("recur"), *[sym(SENTINEL) for _ in args])]
                return lst(sym("do"), *steps)
            if h == "if" and len(it) in (3, 4):
                els = it[3] if len(it) == 4 else sym("nil")
                return lst(sym("if"), self.rw(it[1]), self.rw_tail(it[2], L), self.rw_tail(els, L))
            if h in ("when", "when-not") and len(it) >= 3:
                body = it[2:]; inner = body[0] if len(body) == 1 else lst(sym("do"), *body)
                t = self.rw(it[1]); a = self.rw_tail(inner, L); b = self.rw_tail(sym("nil"), L)
                return lst(sym("if"), t, a, b) if h == "when" else lst(sym("if"), t, b, a)
            if h == "do" and len(it) >= 2:
                return lst(sym("do"), *[self.rw(f) for f in it[1:-1]], self.rw_tail(it[-1], L))
            if h in ("let", "let*") and len(it) >= 3 and isinstance(it[1], Seq):
                return lst(sym(h), Seq("[", [self.rw(b) for b in it[1].items], "]"), *[self.rw(f) for f in it[2:-1]], self.rw_tail(it[-1], L))
            if h in ("if-let", "when-let") and len(it) >= 3 and isinstance(it[1], Seq):
                bnd = Seq("[", [self.rw(b) for b in it[1].items], "]")
                if h == "if-let":
                    els = it[3] if len(it) == 4 else sym("nil")
                    return lst(sym("if-let"), bnd, self.rw_tail(it[2], L), self.rw_tail(els, L))
                body = it[2:]; inner = body[0] if len(body) == 1 else lst(sym("do"), *body)
                return lst(sym("if-let"), bnd, self.rw_tail(inner, L), self.rw_tail(sym("nil"), L))
            if h == "cond":
                pairs = it[1:]
                if len(pairs) % 2: L["ok"] = False; L["why"] = "odd cond"; return x
                out = [sym("cond")]; has_default = False
                for t, v in zip(pairs[0::2], pairs[1::2]):
                    out += [self.rw(t), self.rw_tail(v, L)]
                    if is_sym(t, ":else", "true", ":default"): has_default = True
                if not has_default: out += [sym(":else"), self.rw_tail(sym("nil"), L)]
                return lst(*out)
            if h == "case" and len(it) >= 3:
                rest = it[2:]; out = [sym("case"), self.rw(it[1])]
                if len(rest) % 2 == 1:
                    for k, v in zip(rest[0:-1:2], rest[1:-1:2]): out += [k, self.rw_tail(v, L)]
                    out.append(self.rw_tail(rest[-1], L))
                else:
                    for k, v in zip(rest[0::2], rest[1::2]): out += [k, self.rw_tail(v, L)]
                return lst(*out)
            if h in ("loop", "fn", "fn*", "dotimes", "doseq", "while", "try", "letfn", "condp", "throw"):
                if h in ("try", "letfn", "condp", "throw"): L["ok"] = False; L["why"] = h; return x
                return self.exit_value(self.rw(x), L)   # a nested loop's value is this loop's exit value
            if self._target_recur(x):   # a recur hidden in a form this walker does not know
                L["ok"] = False; L["why"] = "recur under " + str(h); return x
            return self.exit_value(self.rw(x), L)
        if isinstance(x, Prefix) and x.p not in ("'", "`") and self._target_recur(x):
            L["ok"] = False; L["why"] = "recur under prefix"; return x
        return self.exit_value(self.rw(x), L)

    # ── the file ──
    def rewrite_file(self, forms):
        out = []; ns_at = -1
        for k, f in enumerate(forms):
            h = head(f)
            if h == "ns": ns_at = len(out); out.append(f); continue
            if h in ("defn", "defn-") and "T1" in self.only: out.append(self.rw_fn(f, 1)); continue
            if h in ("def", "defonce"): out.append(Seq(f.o, [self.rw(it) for it in f.items], f.c)); continue
            if h in DEF_HEADS: out.append(f); continue
            if "T4" in self.only and isinstance(f, Seq) and f.o == "(":
                u = self.unit_sym(); self.log.append(f"  T4 wrap top-level ({h})")
                out.append(lst(sym("let"), vec(u, lst(sym(UNIT_BEGIN))), self.rw(f), lst(sym(UNIT_END), u))); continue
            out.append(self.rw(f))
        out[ns_at + 1:ns_at + 1] = self.defs
        return out

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in", dest="inp", required=True); ap.add_argument("--out", required=True)
    ap.add_argument("--rows", default=None); ap.add_argument("--only", default="T1,T2,T3,T4")
    a = ap.parse_args()
    only = set(a.only.split(",")); rows = a.rows.split(",") if a.rows else sorted(os.listdir(a.inp))
    logf = open(os.path.join(a.out, "rewrite-log.txt"), "w") if os.makedirs(a.out, exist_ok=True) is None else None
    for row in rows:
        d = os.path.join(a.inp, row, "vs")
        if not os.path.isdir(d): continue
        for fn in sorted(os.listdir(d)):
            if not fn.endswith(".vs"): continue
            src = open(os.path.join(d, fn)).read()
            rw = Rewriter(only)
            try:
                forms = read_all(src); out = rw.rewrite_file(forms)
            except Exception as e:
                logf.write(f"{row}/{fn}: FAILED {e!r}\n"); print(f"{row}/{fn}: FAILED {e!r}"); continue
            os.makedirs(os.path.join(a.out, row, "vs"), exist_ok=True)
            with open(os.path.join(a.out, row, "vs", fn), "w") as fh:
                fh.write(f";; REWRITTEN by scope_rewrite.py (the S1 spike: a scope per form, spelled with rt-unit-begin / rt-unit-end + mailbox atoms)\n")
                fh.write(";; from " + os.path.join(row, "vs", fn) + " — the program's algorithm, data and output are unchanged\n")
                for f in out: fh.write(pr(f) + "\n\n")
            logf.write(f"{row}/{fn}: {rw.n_mb} mailboxes\n" + "\n".join(rw.log) + "\n")
            print(f"{row}/{fn}: {rw.n_mb} mailboxes, {sum(1 for l in rw.log if 'wrap' in l)} wraps, {sum(1 for l in rw.log if 'skip' in l)} skips")
    logf.close()

if __name__ == "__main__": main()
