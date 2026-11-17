import java.util.*;
import org.teavm.ast.*;
import org.teavm.ast.decompilation.Decompiler;
import org.teavm.model.*;
import org.teavm.model.optimization.UnusedVariableElimination;
import org.teavm.parsing.ClasspathClassHolderSource;

public class Probe3 {
    static void dumpStmt(Statement s, StringBuilder sb, int depth) {
        if (s == null) return;
        String pad = "  ".repeat(depth);
        if (s instanceof AssignmentStatement) {
            AssignmentStatement a = (AssignmentStatement) s;
            sb.append(pad).append("ASSIGN ").append(expr(a.getLeftValue())).append(" = ").append(expr(a.getRightValue())).append("\n");
        } else if (s instanceof SequentialStatement) {
            for (Statement p : ((SequentialStatement) s).getSequence()) dumpStmt(p, sb, depth);
        } else if (s instanceof ConditionalStatement) {
            ConditionalStatement c = (ConditionalStatement) s;
            sb.append(pad).append("IF ").append(expr(c.getCondition())).append("\n");
            for (Statement p : c.getConsequent()) dumpStmt(p, sb, depth + 1);
            for (Statement p : c.getAlternative()) dumpStmt(p, sb, depth + 1);
        } else if (s instanceof BlockStatement) {
            for (Statement p : ((BlockStatement) s).getBody()) dumpStmt(p, sb, depth + 1);
        } else if (s instanceof TryCatchStatement) {
            TryCatchStatement t = (TryCatchStatement) s;
            for (Statement p : t.getProtectedBody()) dumpStmt(p, sb, depth + 1);
            for (Statement p : t.getHandler()) dumpStmt(p, sb, depth + 1);
        } else {
            sb.append(pad).append(s.getClass().getSimpleName()).append(" ").append(exprStr(s)).append("\n");
        }
    }
    static String exprStr(Object o) { return ""; }
    static String expr(Expr e) {
        if (e == null) return "null";
        if (e instanceof VariableExpr) return "$" + ((VariableExpr) e).getIndex();
        if (e instanceof ConstantExpr) return "const(" + ((ConstantExpr) e).getValue() + ")";
        if (e instanceof InvocationExpr) {
            InvocationExpr iv = (InvocationExpr) e;
            StringBuilder sb = new StringBuilder("call " + iv.getMethod() + "(");
            for (Expr a : iv.getArguments()) sb.append(expr(a)).append(",");
            return sb.append(")").toString();
        }
        if (e instanceof CastExpr) return "cast(" + expr(((CastExpr) e).getValue()) + ")";
        if (e instanceof QualificationExpr) return "qual(" + expr(((QualificationExpr) e).getQualified()) + ")";
        return e.getClass().getSimpleName();
    }
    public static void main(String[] args) throws Exception {
        ClasspathClassHolderSource src = new ClasspathClassHolderSource(new ReferenceCache());
        ClassHolder cls = src.get("clojure.core$reduce");
        for (MethodHolder m : cls.getMethods()) {
            if (m.getName().equals("invokeStatic") && m.getDescriptor().parameterCount() == 3 && m.getProgram() != null) {
                new org.teavm.model.optimization.GlobalValueNumbering(false).optimize(m.getProgram());
                new UnusedVariableElimination().optimize(m, m.getProgram());
                Decompiler d = new Decompiler(src, new HashSet<>(), false);
                RegularMethodNode node = d.decompileRegular(m);
                StringBuilder sb = new StringBuilder();
                dumpStmt(node.getBody(), sb, 0);
                System.out.println(sb);
                System.out.println("VARS " + node.getVariables().size());
            }
        }
    }
}
