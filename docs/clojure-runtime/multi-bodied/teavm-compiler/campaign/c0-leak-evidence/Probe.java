import org.teavm.model.ReferenceCache;
import org.teavm.model.*;
import org.teavm.model.instructions.*;
import org.teavm.model.optimization.UnusedVariableElimination;
import org.teavm.parsing.ClasspathClassHolderSource;

public class Probe {
    static void dump(String tag, Program p) {
        System.out.println("=== " + tag + " vars=" + p.variableCount() + " blocks=" + p.basicBlockCount());
        for (int i = 0; i < p.basicBlockCount(); i++) {
            BasicBlock b = p.basicBlockAt(i);
            for (Phi phi : b.getPhis()) {
                System.out.println("  phi " + phi.getReceiver().getIndex() + " <- " +
                    phi.getIncomings().stream().map(in -> String.valueOf(in.getValue().getIndex())).reduce("", (a, c) -> a + " " + c));
            }
            for (Instruction insn : b) {
                System.out.println("  " + insn.getClass().getSimpleName() + " " + describe(insn));
            }
        }
    }
    static String describe(Instruction insn) {
        StringBuilder sb = new StringBuilder();
        if (insn instanceof AssignInstruction) {
            AssignInstruction a = (AssignInstruction) insn;
            sb.append("recv=").append(a.getReceiver().getIndex()).append(" assignee=").append(a.getAssignee().getIndex());
        } else if (insn instanceof NullConstantInstruction) {
            sb.append("recv=").append(((NullConstantInstruction) insn).getReceiver().getIndex());
        } else if (insn instanceof InvokeInstruction) {
            InvokeInstruction iv = (InvokeInstruction) insn;
            sb.append("recv=").append(iv.getReceiver() == null ? "-" : iv.getReceiver().getIndex())
              .append(" method=").append(iv.getMethod()).append(" args=");
            for (Variable v : iv.getArguments()) sb.append(v.getIndex()).append(',');
        }
        return sb.toString();
    }
    public static void main(String[] args) throws Exception {
        ClasspathClassHolderSource src = new ClasspathClassHolderSource(new ReferenceCache());
        ClassHolder cls = src.get("clojure.core$reduce");
        for (MethodHolder m : cls.getMethods()) {
            if (m.getName().equals("invokeStatic") && m.getProgram() != null) {
                System.out.println("METHOD " + m.getReference());
                Program p = m.getProgram();
                dump("PARSED", p);
                new UnusedVariableElimination().optimize(m, p);
                dump("AFTER UnusedVariableElimination (" + UnusedVariableElimination.class.getProtectionDomain().getCodeSource().getLocation() + ")", p);
            }
        }
    }
}
