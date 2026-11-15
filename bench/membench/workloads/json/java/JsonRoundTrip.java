/* json-parse-reserialize — Track 2. Variant: rules-faithful.
 * Hand-rolled recursive-descent parser to an ordered DOM (the
 * JDK has no built-in JSON), aggregates, canonical serializer —
 * the same design as the C reference (numbers keep their literal
 * text).
 */
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

public class JsonRoundTrip {

    enum Kind { JNULL, JBOOL, JNUM, JSTR, JARR, JOBJ }

    static class Node {
        Kind kind;
        boolean boolVal;
        String literal;
        double dval;
        String str;
        List<Node> items = new ArrayList<>();
        List<String> keys = new ArrayList<>();
        List<Node> vals = new ArrayList<>();
        Node(Kind k) { kind = k; }
    }

    static class Parser {
        final String s;
        int i = 0;
        Parser(String s) { this.s = s; }

        void ws() {
            while (i < s.length() && " \t\n\r".indexOf(s.charAt(i)) >= 0) i++;
        }

        Node value() {
            ws();
            char c = s.charAt(i);
            switch (c) {
                case '{': {
                    i++;
                    Node n = new Node(Kind.JOBJ);
                    ws();
                    if (s.charAt(i) == '}') { i++; return n; }
                    while (true) {
                        ws();
                        String key = string();
                        ws();
                        if (s.charAt(i) != ':') throw new RuntimeException("expected :");
                        i++;
                        n.keys.add(key);
                        n.vals.add(value());
                        ws();
                        if (s.charAt(i) == ',') { i++; continue; }
                        if (s.charAt(i) == '}') { i++; return n; }
                        throw new RuntimeException("expected , or }");
                    }
                }
                case '[': {
                    i++;
                    Node n = new Node(Kind.JARR);
                    ws();
                    if (s.charAt(i) == ']') { i++; return n; }
                    while (true) {
                        n.items.add(value());
                        ws();
                        if (s.charAt(i) == ',') { i++; continue; }
                        if (s.charAt(i) == ']') { i++; return n; }
                        throw new RuntimeException("expected , or ]");
                    }
                }
                case '"': {
                    Node n = new Node(Kind.JSTR);
                    n.str = string();
                    return n;
                }
                case 't': i += 4; { Node n = new Node(Kind.JBOOL); n.boolVal = true; return n; }
                case 'f': i += 5; { Node n = new Node(Kind.JBOOL); n.boolVal = false; return n; }
                case 'n': i += 4; return new Node(Kind.JNULL);
                default: {
                    int start = i;
                    while (i < s.length() && "0123456789-+.eE".indexOf(s.charAt(i)) >= 0) i++;
                    Node n = new Node(Kind.JNUM);
                    n.literal = s.substring(start, i);
                    n.dval = Double.parseDouble(n.literal);
                    return n;
                }
            }
        }

        String string() {
            if (s.charAt(i) != '"') throw new RuntimeException("expected string");
            i++;
            StringBuilder sb = new StringBuilder();
            while (true) {
                char c = s.charAt(i++);
                if (c == '"') return sb.toString();
                if (c == '\\') {
                    char e = s.charAt(i++);
                    switch (e) {
                        case 'n': sb.append('\n'); break;
                        case 't': sb.append('\t'); break;
                        case 'r': sb.append('\r'); break;
                        case 'b': sb.append('\b'); break;
                        case 'f': sb.append('\f'); break;
                        case 'u': {
                            int code = Integer.parseInt(s.substring(i, i + 4), 16);
                            i += 4;
                            sb.append(code < 128 ? (char) code : '?');
                            break;
                        }
                        default: sb.append(e);
                    }
                } else {
                    sb.append(c);
                }
            }
        }
    }

    static long fnv = 0;
    static void emit(String text) {
        for (int i = 0; i < text.length(); i++) {
            fnv ^= (text.charAt(i) & 0xFF);
            fnv *= 1099511628211L;
        }
    }

    static void serialize(Node n) {
        switch (n.kind) {
            case JNULL: emit("null"); break;
            case JBOOL: emit(n.boolVal ? "true" : "false"); break;
            case JNUM: emit(n.literal); break;
            case JSTR: {
                emit("\"");
                for (int i = 0; i < n.str.length(); i++) {
                    char c = n.str.charAt(i);
                    if (c == '"' || c == '\\') emit("\\");
                    emit(String.valueOf(c));
                }
                emit("\"");
                break;
            }
            case JARR: {
                emit("[");
                for (int i = 0; i < n.items.size(); i++) {
                    if (i > 0) emit(",");
                    serialize(n.items.get(i));
                }
                emit("]");
                break;
            }
            case JOBJ: {
                emit("{");
                for (int i = 0; i < n.keys.size(); i++) {
                    if (i > 0) emit(",");
                    emit("\"");
                    emit(n.keys.get(i));
                    emit("\":");
                    serialize(n.vals.get(i));
                }
                emit("}");
                break;
            }
        }
    }

    static Node objGet(Node o, String key) {
        for (int i = 0; i < o.keys.size(); i++) {
            if (o.keys.get(i).equals(key)) return o.vals.get(i);
        }
        return null;
    }

    public static void main(String[] args) throws Exception {
        byte[] bytes = Files.readAllBytes(Path.of(args[0]));
        long inputFnv = -3750763034362895579L;
        for (byte b : bytes) {
            inputFnv ^= (b & 0xFF);
            inputFnv *= 1099511628211L;
        }
        Node root = new Parser(new String(bytes, java.nio.charset.StandardCharsets.UTF_8)).value();

        long sumIds = 0;
        double sumScores = 0.0;
        long nameChars = 0;
        for (Node rec : root.items) {
            sumIds += Long.parseLong(objGet(rec, "id").literal);
            sumScores += objGet(rec, "score").dval;
            nameChars += objGet(rec, "name").str.length();
        }

        fnv = -3750763034362895579L;
        serialize(root);

        System.out.println("count " + root.items.size());
        System.out.println("sum_ids " + sumIds);
        System.out.printf("sum_scores %.3f%n", sumScores);
        System.out.println("name_chars " + nameChars);
        System.out.printf("roundtrip_fnv %016x%n", fnv);
        System.out.printf("input_fnv %016x%n", inputFnv);
    }
}
