# cljs-ns.awk — scripts/cljs-ns's `requires`, `guarded` and `gitdeps` readings in awk, so `vs run` starts no python3
# (operator, 2026-11-22: `vs` must not need Python to run a program). The same reader, rule for rule: strip_noise (strings
# blanked, or kept for gitdeps; comments and character literals removed), Reader (lists, vectors, maps, sets, reader
# conditionals, `#_` discards, `#tag form`, quote / syntax-quote / unquote / metadata prefixes, tokens), select (a
# reader conditional replaced by its arm for the feature, then :default; a splicing one spliced), spec_names, and the
# three readings over them. scripts/cljs-ns stays the reference (VS_NS_READER=py in scripts/vs-wasm-leg runs it) and the
# keeper of `symtab-ns` and `scan`, which are not on the run path. Byte-oriented (mawk 1.3.4 and gawk both): every
# delimiter is ASCII, so a UTF-8 name passes through whole.
#
#   awk -v mode=requires|guarded|gitdeps -v feature=clj|cljs|vs -f scripts/cljs-ns.awk <file>
#
# Prints what `python3 scripts/cljs-ns <mode> <file> <feature>` prints, one answer a line (an empty answer prints nothing,
# where the Python printed one empty line: every caller reads it through a command substitution or `tr`).
#
# NO DEEP RECURSION: mawk's evaluation stack holds 1024 cells, and a kernel port nests deeper than that allows a
# recursive reader (MEASURED: `awk: program limit exceeded: eval stack size=1024` on src/vs/kernel/wasm/eve_hamt_util.vs).
# The reader keeps its open forms on an explicit stack, and `guarded` walks with one; select and spec_names recurse only
# over an ns form's clauses, a require's specs and reader-conditional chains, which are shallow.
#
# THE NOISE is skipped where the reader meets it, not stripped first (a stripped copy of a 1 MB source costs seconds in
# awk's string concatenation): ws() steps over whitespace, a `;` comment and a character literal (`\` and the next
# character, then up to a token end — what strip_noise turns into one space); a token ends at a token end or a `\`; a
# string is stepped over escape-aware in both modes (strip_noise's blanked "" reads as the same one token).
BEGIN { TE = " \t\r\n,()[]{}\";"; WS = " \t\r\n,"; NN = 0; src = ""; RS = "\001\002\003\004" }
{ src = src $0 }
END {
  KEEP = (mode == "gitdeps" || mode == "paths")
  T = src; N = length(T); P = 1
  if (mode == "requires") do_requires()
  else if (mode == "guarded") do_guarded()
  else if (mode == "gitdeps") do_gitdeps()
  else if (mode == "paths") do_paths()
  else { print "cljs-ns.awk: mode is requires, guarded, gitdeps or paths" > "/dev/stderr"; exit 2 }
}

# ── the reader: a node is NK[id] (kind: ( [ { #{ #? ^ S A), NT[id] (an atom's text, a kept string's text, a reader
# conditional's splice flag), NC[id] children CH[id,k]; -1 stands for a closer (Reader's ('end', c)). read_all() reads
# the top-level forms into TOP[1..TN] (a top-level closer is skipped, as every reading skipped it); with stop_at_ns it
# stops after the first (ns …) form, as Reader stopped there.
function node(k) { NN++; NK[NN] = k; NT[NN] = ""; NC[NN] = 0; return NN }
function add(p, c) { NC[p]++; CH[p, NC[p]] = c }
function ws(   c) {
  while (P <= N) {
    c = substr(T, P, 1)
    if (index(WS, c)) P++
    else if (c == ";") { while (P <= N && substr(T, P, 1) != "\n") P++ }
    else if (c == "\\" && P + 1 <= N) { P += 2; while (P <= N && index(TE, substr(T, P, 1)) == 0) P++ }
    else return
  }
}
# the open contexts: SK[s] "C" a collection SN[s] (closed by any closer), "D" a form to discard (`#_`, a `#tag`, the
# meta of a non-kept `^`: the next form or closer, whatever it is, is dropped), "M" a kept `^` node SN[s] (its next two)
function push(k, n) { SP++; SK[SP] = k; SN[SP] = n }
function deliver(item) {
  while (1) {
    if (SP == 0) {
      if (item > 0) { TOP[++TN] = item; if (stop_at_ns && head_is(item, "ns", "ns")) DONE = 1 }
      return
    }
    if (SK[SP] == "D") { SP--; return }
    if (SK[SP] == "M") { add(SN[SP], item); if (NC[SN[SP]] < 2) return; item = SN[SP]; SP--; continue }
    if (item == -1) { item = SN[SP]; SP--; continue }
    add(SN[SP], item); return
  }
}
function read_all(stop_ns,   c, nx, id, sp, j) {
  SP = 0; TN = 0; DONE = 0; stop_at_ns = stop_ns
  while (!DONE) {
    ws()
    if (P > N) break
    c = substr(T, P, 1)
    if (c == "(" || c == "[" || c == "{") { P++; push("C", node(c)); continue }
    if (c == ")" || c == "]" || c == "}") { P++; deliver(-1); continue }
    if (c == "#") {
      nx = (P + 1 <= N) ? substr(T, P + 1, 1) : ""
      if (nx == "?") {
        P += 2; sp = 0
        if (P <= N && substr(T, P, 1) == "@") { sp = 1; P++ }
        ws(); P++
        id = node("#?"); NT[id] = sp; push("C", id); continue
      }
      if (nx == "_") { P += 2; push("D", 0); continue }
      if (nx == "{") { P += 2; push("C", node("#{")); continue }
      if (nx == "(") { P += 2; push("C", node("(")); continue }
      P++; push("D", 0); continue
    }
    if (index("'`~@^", c)) {
      P++
      if (c == "~" && P <= N && substr(T, P, 1) == "@") P++
      if (c == "^") { if (KEEP) push("M", node("^")); else push("D", 0) }
      continue
    }
    if (c == "\"") {
      j = P + 1
      while (j <= N && substr(T, j, 1) != "\"") j += (substr(T, j, 1) == "\\") ? 2 : 1
      if (KEEP) { id = node("S"); NT[id] = substr(T, P + 1, j - P - 1) } else { id = node("A"); NT[id] = "\"" }
      P = (j + 1 < N + 1) ? j + 1 : N + 1
      deliver(id); continue
    }
    j = P
    while (j <= N && index(TE, substr(T, j, 1)) == 0 && substr(T, j, 1) != "\\") j++
    if (j == P) j++
    id = node("A"); NT[id] = substr(T, P, j - P); P = j
    deliver(id)
  }
  # the end of the text closes every open form (Reader's until returned what it had; a discard took nothing)
  while (SP > 0 && !DONE) {
    if (SK[SP] == "D") { SP--; continue }
    id = SN[SP]; SP--; deliver(id)
  }
}

# ── select: the children of src, reader conditionals resolved for the feature, appended to dst (a copy, as select made)
function coll(k) { return k == "(" || k == "[" || k == "{" || k == "#{" }
function sel_into(src, dst,   k) { for (k = 1; k <= NC[src]; k++) sel_item(CH[src, k], dst) }
function chosen_of(it,   q, key) {   # a reader conditional's arm for the feature, then :default; 0 when none matches
  for (q = 1; q + 1 <= NC[it]; q += 2) {
    key = CH[it, q]
    if (key > 0 && NK[key] == "A" && (NT[key] == ":" feature || NT[key] == ":default")) return CH[it, q + 1]
  }
  return 0
}
function sel_item(it, dst,   chosen, nn) {
  if (it <= 0) return
  if (NK[it] == "#?") {
    if (!(chosen = chosen_of(it)) || chosen < 0) return
    if (NT[it] == 1 && (NK[chosen] == "(" || NK[chosen] == "[")) sel_into(chosen, dst)
    else sel_item(chosen, dst)
  } else if (coll(NK[it])) {
    nn = node(NK[it]); sel_into(it, nn); add(dst, nn)
  } else add(dst, it)
}
# expand: one item's selection WITHOUT copying a collection (its own children are resolved when it is visited), into
# EX[1..EXN] — the walk's lazy select
function expand(it,   chosen, k) {
  if (it <= 0) return
  if (NK[it] == "#?") {
    if (!(chosen = chosen_of(it)) || chosen < 0) return
    if (NT[it] == 1 && (NK[chosen] == "(" || NK[chosen] == "[")) { for (k = 1; k <= NC[chosen]; k++) expand(CH[chosen, k]) }
    else expand(chosen)
  } else EX[++EXN] = it
}
function selected(it,   s) {   # a copy of one item with its reader conditionals resolved (a collection's whole subtree)
  if (it <= 0 || !coll(NK[it])) return it
  s = node(NK[it]); sel_into(it, s); return s
}

# spec_names: the namespaces one (selected) :require spec names, appended to the list L (LN entries)
function spec_names(spec, prefix,   head, p, k) {
  if (spec <= 0) return
  if (NK[spec] == "A") {
    if (substr(NT[spec], 1, 1) == ":" || substr(NT[spec], 1, 1) == "\"") return
    L[++LN] = (prefix != "") ? prefix "." NT[spec] : NT[spec]; return
  }
  if (!coll(NK[spec]) || NC[spec] == 0) return
  head = CH[spec, 1]
  if (NK[spec] == "[") {
    if (head > 0 && NK[head] == "A" && substr(NT[head], 1, 1) != ":" && substr(NT[head], 1, 1) != "\"")
      L[++LN] = (prefix != "") ? prefix "." NT[head] : NT[head]
    return
  }
  if (NK[spec] == "(" && head > 0 && NK[head] == "A") {
    p = (prefix != "") ? prefix "." NT[head] : NT[head]
    for (k = 2; k <= NC[spec]; k++) spec_names(CH[spec, k], p)
  }
}
function head_is(id, a, b) { return id > 0 && NK[id] == "(" && NC[id] > 0 && CH[id, 1] > 0 && NK[CH[id, 1]] == "A" && (NT[CH[id, 1]] == a || NT[CH[id, 1]] == b) }

function ns_form(   k) {   # the first top-level (ns …) form, or 0
  read_all(1)
  for (k = 1; k <= TN; k++) if (head_is(TOP[k], "ns", "ns")) return TOP[k]
  return 0
}

function do_requires(   f, s, k, c, j, seen) {
  if (!(f = ns_form())) return
  s = node("("); sel_into(f, s); LN = 0
  for (k = 2; k <= NC[s]; k++) {
    c = CH[s, k]
    if (head_is(c, ":require", ":use")) for (j = 2; j <= NC[c]; j++) spec_names(CH[c, j], "")
  }
  for (k = 1; k <= LN; k++) if (!(L[k] in seen)) { seen[L[k]] = 1; print L[k] }
}

# guarded: Python's recursive walk over every selected top-level form, as a stack walk (WN[], WT[]: node, inside a try)
function do_guarded(   k, j, t, f, tr, h, m, base, c, sp, seen) {
  read_all(0); INN = 0; WSP = 0
  for (k = TN; k >= 1; k--) {   # each top-level form's selection, pushed so the first pops first
    EXN = 0; expand(TOP[k])
    for (j = EXN; j >= 1; j--) { WSP++; WN[WSP] = EX[j]; WT[WSP] = 0 }
  }
  while (WSP > 0) {
    f = WN[WSP]; tr = WT[WSP]; WSP--
    if (f <= 0 || !coll(NK[f])) continue
    EXN = 0; for (j = 1; j <= NC[f]; j++) expand(CH[f, j])
    m = EXN; for (j = 1; j <= m; j++) E[j] = EX[j]
    h = (NK[f] == "(" && m > 0 && NK[E[1]] == "A") ? NT[E[1]] : "\001"
    if (h == "require" || h == "clojure.core/require" || h == "use" || h == "clojure.core/use") {
      for (j = 2; j <= m; j++) {
        LN = 0; spec_names(selected(E[j]), "")
        for (c = 1; c <= LN; c++) if (tr) IN[++INN] = L[c]; else OUT[L[c]] = 1
      }
      continue
    }
    if (h == "ns") {
      for (j = 2; j <= m; j++) {
        sp = selected(E[j])
        if (head_is(sp, ":require", ":use")) for (c = 2; c <= NC[sp]; c++) {
          LN = 0; spec_names(CH[sp, c], "")
          for (t = 1; t <= LN; t++) OUT[L[t]] = 1
        }
      }
      continue
    }
    t = tr || h == "try" || h == "clojure.core/try"
    base = WSP
    for (j = m; j >= 1; j--) { WSP++; WN[WSP] = E[j]; WT[WSP] = t }
  }
  for (k = 1; k <= INN; k++) if (!(IN[k] in OUT) && !(IN[k] in seen)) { seen[IN[k]] = 1; print IN[k] }
}

# ── gitdeps (the kept reading: strings as S nodes, metadata as ^ nodes)
function atom_text(x) { return (x > 0 && (NK[x] == "A" || NK[x] == "S")) ? NT[x] : "\001" }
function unescape(t,   o, i, n, c) {
  o = ""; n = length(t)
  for (i = 1; i <= n; i++) {
    c = substr(t, i, 1)
    if (c == "\\" && i < n && substr(t, i + 1, 1) != "\n") { i++; c = substr(t, i, 1) }
    o = o c
  }
  return o
}
function or2(a, b) { return (a != "") ? a : b }
function do_gitdeps(   f, s, k, c, j, spec, head, m, q, key, val, v, repo, pin, sk, seen, u, r) {
  if (!(f = ns_form())) return
  s = node("("); sel_into(f, s)
  for (k = 2; k <= NC[s]; k++) {
    c = CH[s, k]
    if (!head_is(c, ":require", ":use")) continue
    for (j = 2; j <= NC[c]; j++) {
      spec = CH[c, j]
      if (spec <= 0 || NK[spec] != "[" || NC[spec] == 0) continue
      split("", META); split("", OPTS)
      head = CH[spec, 1]
      if (head > 0 && NK[head] == "^") {
        m = CH[head, 1]; head = CH[head, 2]
        if (m > 0 && NK[m] == "A" && substr(NT[m], 1, 1) == ":") META[NT[m]] = "true"
        else if (m > 0 && NK[m] == "{") {
          for (q = 1; q + 1 <= NC[m]; q += 2) {
            key = atom_text(CH[m, q]); val = CH[m, q + 1]; v = atom_text(val)
            if (key != "\001" && v != "\001") META[key] = (NK[val] == "S") ? unescape(v) : v
          }
        }
      }
      if (head <= 0 || NK[head] != "A" || substr(NT[head], 1, 1) == ":" || (":js" in META)) continue
      for (q = 2; q + 1 <= NC[spec]; q += 2) {
        key = atom_text(CH[spec, q]); val = CH[spec, q + 1]
        if (key != "\001" && substr(key, 1, 1) == ":") {
          v = atom_text(val)
          if (v != "\001") OPTS[key] = (NK[val] == "S") ? unescape(v) : v
        }
      }
      repo = or2(META[":git/repo"], OPTS[":git/repo"])
      pin = or2(or2(or2(META[":git/sha"], OPTS[":sha"]), or2(META[":git/tag"], OPTS[":tag"])), or2(META[":git/branch"], OPTS[":branch"]))
      if (repo == "" && match(NT[head], /^io\.(github|gitlab)\.[^.]+\../)) {
        u = substr(NT[head], 4); r = index(u, "."); q = substr(u, 1, r - 1); u = substr(u, r + 1)
        r = index(u, "."); repo = "https://" q ".com/" substr(u, 1, r - 1) "/" substr(u, r + 1)
      }
      sk = NT[head] SUBSEP repo SUBSEP pin
      if (repo == "" || (sk in seen)) continue
      seen[sk] = 1
      print NT[head] "\t" repo "\t" pin
    }
  }
}

# paths: a deps.edn's :paths, one a line, as written — the first top-level form a map; its :paths vector's strings
# (an alias keyword in it names no directory and is skipped); no :paths key -> src (Clojure's default); a :paths that is
# not a vector, or a file whose first form is not a map -> nothing. vs.main.compose/project-paths reads the same.
function do_paths(   m, q, v, k) {
  read_all(0)
  if (TN < 1 || NK[m = TOP[1]] != "{") return
  for (q = 1; q + 1 <= NC[m]; q += 2) {
    if (CH[m, q] > 0 && NK[CH[m, q]] == "A" && NT[CH[m, q]] == ":paths") {
      v = CH[m, q + 1]
      if (v <= 0 || NK[v] != "[") return
      for (k = 1; k <= NC[v]; k++) if (CH[v, k] > 0 && NK[CH[v, k]] == "S") print unescape(NT[CH[v, k]])
      return
    }
  }
  print "src"
}
