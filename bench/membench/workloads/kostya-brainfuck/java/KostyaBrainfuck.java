/* kostya-brainfuck — Track 2 port of vs/bench/kostya/brainfuck.js.
 * Variant: rules-faithful — the original interpreter's semantics
 * (op tree, int wrapping cells, loop while cell > 0, %255
 * truncated-remainder checksum). See ../c/brainfuck.c.
 */
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

public class KostyaBrainfuck {

    static final int INC = 0, MOVE = 1, LOOP = 2, PRINT = 3;

    static class Op {
        int kind, v;
        List<Op> children;
        Op(int kind, int v) { this.kind = kind; this.v = v; }
    }

    static class Parser {
        final String src;
        int pos = 0;
        Parser(String src) { this.src = src; }
        List<Op> parseBlock() {
            List<Op> ops = new ArrayList<>();
            while (pos < src.length()) {
                char ch = src.charAt(pos++);
                switch (ch) {
                    case '+': ops.add(new Op(INC, 1)); break;
                    case '-': ops.add(new Op(INC, -1)); break;
                    case '>': ops.add(new Op(MOVE, 1)); break;
                    case '<': ops.add(new Op(MOVE, -1)); break;
                    case '.': ops.add(new Op(PRINT, 0)); break;
                    case '[': {
                        Op loop = new Op(LOOP, 0);
                        loop.children = parseBlock();
                        ops.add(loop);
                        break;
                    }
                    case ']': return ops;
                    default: break;
                }
            }
            return ops;
        }
    }

    static class Tape {
        int[] cells = new int[4096];
        int pos = 0;
        void move(int delta) {
            pos += delta;
            if (pos >= cells.length) {
                int[] next = new int[cells.length * 2];
                System.arraycopy(cells, 0, next, 0, cells.length);
                cells = next;
            }
        }
    }

    static long sum1 = 0, sum2 = 0;
    static StringBuilder out = new StringBuilder();

    static void run(List<Op> ops, Tape tape) {
        for (Op op : ops) {
            switch (op.kind) {
                case INC: tape.cells[tape.pos] += op.v; break;
                case MOVE: tape.move(op.v); break;
                case LOOP: while (tape.cells[tape.pos] > 0) run(op.children, tape); break;
                case PRINT: {
                    int n = tape.cells[tape.pos];
                    out.append((char) n);
                    sum1 = (sum1 + n) % 255;
                    sum2 = (sum2 + sum1) % 255;
                    break;
                }
            }
        }
    }

    public static void main(String[] args) throws Exception {
        String src = Files.readString(Path.of(args[0]));
        List<Op> program = new Parser(src).parseBlock();
        run(program, new Tape());
        System.out.print(out.toString());
        System.out.println("checksum " + ((sum2 << 8) | sum1));
    }
}
