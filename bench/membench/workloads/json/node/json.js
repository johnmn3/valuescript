// json-parse-reserialize — Track 2. Variant: rules-faithful.
// Hand-rolled recursive-descent parser to an ordered DOM — the
// same design as the C reference (numbers keep their literal
// text). NOTE: this port originally used JSON.parse, but
// JSON.parse destroys number literals (42.000 and 42 become the
// same double), so a canonical byte-exact re-serialization is
// impossible from its output; the literal-preserving DOM is the
// only correct construction here. That is a platform fact this
// row records, not a preference.

import fs from "fs";

function parseAll(text) {
  let i = 0;
  const n = text.length;
  function ws() {
    while (i < n && (text[i] === " " || text[i] === "\t" || text[i] === "\n" || text[i] === "\r")) i++;
  }
  function parseString() {
    i++; // opening quote
    let out = "";
    while (true) {
      const c = text[i++];
      if (c === '"') return out;
      if (c === "\\") {
        const e = text[i++];
        switch (e) {
          case "n": out += "\n"; break;
          case "t": out += "\t"; break;
          case "r": out += "\r"; break;
          case "b": out += "\b"; break;
          case "f": out += "\f"; break;
          case "u": {
            const code = parseInt(text.slice(i, i + 4), 16);
            i += 4;
            out += code < 128 ? String.fromCharCode(code) : "?";
            break;
          }
          default: out += e;
        }
      } else {
        out += c;
      }
    }
  }
  function parseValue() {
    ws();
    const c = text[i];
    if (c === "{") {
      i++; ws();
      const pairs = [];
      if (text[i] === "}") { i++; return ["obj", pairs]; }
      while (true) {
        ws();
        const k = parseString();
        ws(); i++; // colon
        pairs.push([k, parseValue()]);
        ws();
        if (text[i++] === "}") return ["obj", pairs];
      }
    }
    if (c === "[") {
      i++; ws();
      const items = [];
      if (text[i] === "]") { i++; return ["arr", items]; }
      while (true) {
        items.push(parseValue());
        ws();
        if (text[i++] === "]") return ["arr", items];
      }
    }
    if (c === '"') return ["str", parseString()];
    if (c === "t") { i += 4; return ["bool", true]; }
    if (c === "f") { i += 5; return ["bool", false]; }
    if (c === "n") { i += 4; return ["null"]; }
    const start = i;
    while (i < n && "0123456789-+.eE".includes(text[i])) i++;
    const lit = text.slice(start, i);
    return ["num", lit, parseFloat(lit)];
  }
  return parseValue();
}

const PRIME = 0x100000001b3n, MASK = 0xffffffffffffffffn, OFFSET = 0xcbf29ce484222325n;

function serialize(node, emit) {
  const [kind, x] = node;
  switch (kind) {
    case "null": emit("null"); break;
    case "bool": emit(x ? "true" : "false"); break;
    case "num": emit(x); break;
    case "str":
      emit('"');
      for (const c of x) {
        if (c === '"' || c === "\\") emit("\\");
        emit(c);
      }
      emit('"');
      break;
    case "arr":
      emit("[");
      x.forEach((item, idx) => { if (idx) emit(","); serialize(item, emit); });
      emit("]");
      break;
    case "obj":
      emit("{");
      x.forEach(([k, v], idx) => {
        if (idx) emit(",");
        emit('"'); emit(k); emit('":');
        serialize(v, emit);
      });
      emit("}");
      break;
  }
}

function objGet(obj, key) {
  const pair = obj[1].find(([k]) => k === key);
  return pair && pair[1];
}

function main() {
  const bytes = fs.readFileSync(process.argv[2]);
  let inputFnv = OFFSET;
  for (let i = 0; i < bytes.length; i++) {
    inputFnv ^= BigInt(bytes[i]);
    inputFnv = (inputFnv * PRIME) & MASK;
  }
  const root = parseAll(bytes.toString("utf8"));
  const records = root[1];

  let sumIds = 0, sumScores = 0.0, nameChars = 0;
  for (const rec of records) {
    sumIds += parseInt(objGet(rec, "id")[1], 10);
    sumScores += objGet(rec, "score")[2];
    nameChars += objGet(rec, "name")[1].length;
  }

  let rt = OFFSET;
  const emit = (s) => {
    for (let i = 0; i < s.length; i++) {
      rt ^= BigInt(s.charCodeAt(i));
      rt = (rt * PRIME) & MASK;
    }
  };
  serialize(root, emit);

  console.log(`count ${records.length}`);
  console.log(`sum_ids ${sumIds}`);
  console.log(`sum_scores ${sumScores.toFixed(3)}`);
  console.log(`name_chars ${nameChars}`);
  console.log(`roundtrip_fnv ${rt.toString(16).padStart(16, "0")}`);
  console.log(`input_fnv ${inputFnv.toString(16).padStart(16, "0")}`);
}

main();
