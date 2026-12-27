package sister;

import java.util.HashMap;
import java.util.Map;
import org.teavm.model.BasicBlock;
import org.teavm.model.ClassHolder;
import org.teavm.model.ClassHolderTransformer;
import org.teavm.model.ClassHolderTransformerContext;
import org.teavm.model.Instruction;
import org.teavm.model.MethodHolder;
import org.teavm.model.MethodReference;
import org.teavm.model.instructions.BinaryInstruction;
import org.teavm.model.instructions.BinaryOperation;
import org.teavm.model.instructions.IntegerConstantInstruction;
import org.teavm.model.instructions.InvocationType;
import org.teavm.model.instructions.InvokeInstruction;
import org.teavm.model.instructions.LongConstantInstruction;
import org.teavm.model.instructions.NumericOperandType;

/**
 * Integer division as Java has it: by zero it throws, and the least value by -1 is itself. TeaVM 0.14.1's C target writes C's
 * own `/` and `%`, where both are undefined and wasm's division traps, ending the program the seat runs in. A division by a
 * constant other than 0 and -1 stays as it is; any other becomes a call of the checks below, which TeaVM's inliner takes in.
 */
public final class Division implements ClassHolderTransformer {
    @Override
    public void transformClass(ClassHolder cls, ClassHolderTransformerContext context) {
        if (cls.getName().startsWith("org.teavm.") || cls.getName().equals(Checked.class.getName())) {
            return;   // the collector and its kin run where nothing may throw
        }
        for (MethodHolder m : cls.getMethods()) {
            if (m.getProgram() == null) {
                continue;
            }
            Map<Integer, Long> constants = null;
            for (BasicBlock b : m.getProgram().getBasicBlocks()) {
                Instruction next;
                for (Instruction i = b.getFirstInstruction(); i != null; i = next) {
                    next = i.getNext();
                    if (!(i instanceof BinaryInstruction)) {
                        continue;
                    }
                    BinaryInstruction d = (BinaryInstruction) i;
                    boolean isLong = d.getOperandType() == NumericOperandType.LONG;
                    boolean divide = d.getOperation() == BinaryOperation.DIVIDE;
                    if (!divide && d.getOperation() != BinaryOperation.MODULO
                            || !isLong && d.getOperandType() != NumericOperandType.INT) {
                        continue;
                    }
                    if (constants == null) {
                        constants = constantsOf(m);
                    }
                    Long by = constants.get(d.getSecondOperand().getIndex());
                    if (by != null && by != 0 && by != -1) {
                        continue;
                    }
                    Class<?> t = isLong ? long.class : int.class;
                    InvokeInstruction call = new InvokeInstruction();
                    call.setType(InvocationType.SPECIAL);
                    call.setMethod(new MethodReference(Checked.class, divide ? "divide" : "remainder", t, t, t));
                    call.setArguments(d.getFirstOperand(), d.getSecondOperand());
                    call.setReceiver(d.getReceiver());
                    call.setLocation(d.getLocation());
                    d.replace(call);
                }
            }
        }
    }

    // the variables a program sets once, to a constant (the parser's program is SSA: a variable has one definition)
    private static Map<Integer, Long> constantsOf(MethodHolder m) {
        Map<Integer, Long> out = new HashMap<>();
        for (BasicBlock b : m.getProgram().getBasicBlocks()) {
            for (Instruction i : b) {
                if (i instanceof IntegerConstantInstruction) {
                    IntegerConstantInstruction c = (IntegerConstantInstruction) i;
                    out.put(c.getReceiver().getIndex(), (long) c.getConstant());
                } else if (i instanceof LongConstantInstruction) {
                    LongConstantInstruction c = (LongConstantInstruction) i;
                    out.put(c.getReceiver().getIndex(), c.getConstant());
                }
            }
        }
        return out;
    }

    /** Compiled into the seat. */
    public static final class Checked {
        private Checked() {
        }

        public static int divide(int a, int b) {
            if (b == 0) {
                throw new ArithmeticException("/ by zero");
            }
            return b == -1 ? -a : a / b;
        }

        public static int remainder(int a, int b) {
            if (b == 0) {
                throw new ArithmeticException("/ by zero");
            }
            return b == -1 ? 0 : a % b;
        }

        public static long divide(long a, long b) {
            if (b == 0) {
                throw new ArithmeticException("/ by zero");
            }
            return b == -1 ? -a : a / b;
        }

        public static long remainder(long a, long b) {
            if (b == 0) {
                throw new ArithmeticException("/ by zero");
            }
            return b == -1 ? 0 : a % b;
        }
    }
}
