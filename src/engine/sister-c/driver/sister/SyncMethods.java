package sister;

import org.teavm.model.AccessLevel;
import org.teavm.model.BasicBlock;
import org.teavm.model.ClassHolder;
import org.teavm.model.ClassHolderTransformer;
import org.teavm.model.ClassHolderTransformerContext;
import org.teavm.model.ElementModifier;
import org.teavm.model.MethodHolder;
import org.teavm.model.MethodReference;
import org.teavm.model.Program;
import org.teavm.model.TryCatchBlock;
import org.teavm.model.ValueType;
import org.teavm.model.Variable;
import org.teavm.model.instructions.ClassConstantInstruction;
import org.teavm.model.instructions.ExitInstruction;
import org.teavm.model.instructions.InvocationType;
import org.teavm.model.instructions.InvokeInstruction;
import org.teavm.model.instructions.JumpInstruction;
import org.teavm.model.instructions.MonitorEnterInstruction;
import org.teavm.model.instructions.MonitorExitInstruction;
import org.teavm.model.instructions.RaiseInstruction;

import java.util.ArrayList;

/**
 * Synchronized methods on the C target. TeaVM 0.14.1 takes a synchronized method's monitor in its JavaScript and
 * wasm-gc backends only (MethodBodyRenderer, WasmGCMethodGenerator.wrapSynchronizedMethod); the C backend ignores the
 * modifier, so a synchronized method ran without its lock and wait()/notify() inside one threw
 * IllegalMonitorStateException (MEASURED 2026-12-05: CountDownLatch.await on the sister). Here, at class loading, each
 * synchronized method with a body becomes
 *     monitorenter(lock); try { r = body$vs$sync(args) } catch (any e) { monitorexit(lock); throw e } monitorexit(lock);
 *     return r
 * with its original body moved, unchanged, to the private method body$vs$sync; lock is this, or the class for a static
 * method. The monitor instructions are the ones `synchronized (x) {}` compiles to, which the C backend serves.
 */
public final class SyncMethods implements ClassHolderTransformer {
    static final String SUFFIX = "$vs$sync";

    @Override
    public void transformClass(ClassHolder cls, ClassHolderTransformerContext context) {
        for (MethodHolder m : new ArrayList<>(cls.getMethods())) {
            if (!m.hasModifier(ElementModifier.SYNCHRONIZED) || m.hasModifier(ElementModifier.NATIVE)
                    || m.hasModifier(ElementModifier.ABSTRACT) || m.getProgram() == null
                    || m.getName().endsWith(SUFFIX)) {
                continue;
            }
            wrap(cls, m);
        }
    }

    private static void wrap(ClassHolder cls, MethodHolder m) {
        boolean isStatic = m.hasModifier(ElementModifier.STATIC);
        ValueType[] sig = m.getSignature();
        MethodHolder body = new MethodHolder(m.getName() + SUFFIX, sig);
        body.setLevel(AccessLevel.PRIVATE);
        if (isStatic) {
            body.getModifiers().add(ElementModifier.STATIC);
        }
        body.getModifiers().add(ElementModifier.SYNTHETIC);
        body.setProgram(m.getProgram());
        cls.addMethod(body);

        int nparams = sig.length - 1;
        boolean returns = sig[sig.length - 1] != ValueType.VOID;
        Program p = new Program();
        Variable self = p.createVariable();
        Variable[] params = new Variable[nparams];
        for (int i = 0; i < nparams; i++) {
            params[i] = p.createVariable();
        }
        BasicBlock enter = p.createBasicBlock();
        BasicBlock call = p.createBasicBlock();
        BasicBlock leave = p.createBasicBlock();
        BasicBlock handler = p.createBasicBlock();

        Variable lock = self;
        if (isStatic) {
            lock = p.createVariable();
            ClassConstantInstruction cc = new ClassConstantInstruction();
            cc.setConstant(ValueType.object(cls.getName()));
            cc.setReceiver(lock);
            enter.add(cc);
        }
        MonitorEnterInstruction me = new MonitorEnterInstruction();
        me.setObjectRef(lock);
        enter.add(me);
        JumpInstruction toCall = new JumpInstruction();
        toCall.setTarget(call);
        enter.add(toCall);

        Variable result = returns ? p.createVariable() : null;
        InvokeInstruction inv = new InvokeInstruction();
        inv.setType(InvocationType.SPECIAL);
        inv.setMethod(new MethodReference(cls.getName(), body.getDescriptor()));
        if (!isStatic) {
            inv.setInstance(self);
        }
        inv.setArguments(params);
        inv.setReceiver(result);
        call.add(inv);
        JumpInstruction toLeave = new JumpInstruction();
        toLeave.setTarget(leave);
        call.add(toLeave);
        TryCatchBlock any = new TryCatchBlock();
        any.setHandler(handler);
        any.setExceptionType(null);
        call.getTryCatchBlocks().add(any);

        MonitorExitInstruction mx = new MonitorExitInstruction();
        mx.setObjectRef(lock);
        leave.add(mx);
        ExitInstruction exit = new ExitInstruction();
        exit.setValueToReturn(result);
        leave.add(exit);

        Variable e = p.createVariable();
        handler.setExceptionVariable(e);
        MonitorExitInstruction hx = new MonitorExitInstruction();
        hx.setObjectRef(lock);
        handler.add(hx);
        RaiseInstruction raise = new RaiseInstruction();
        raise.setException(e);
        handler.add(raise);

        m.getModifiers().remove(ElementModifier.SYNCHRONIZED);
        m.setProgram(p);
    }
}
