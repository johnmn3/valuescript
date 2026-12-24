package ejt.nojava;

import org.teavm.model.AccessLevel;
import org.teavm.model.ClassHolder;
import org.teavm.model.ClassHolderTransformer;
import org.teavm.model.ClassHolderTransformerContext;
import org.teavm.model.ElementModifier;
import org.teavm.model.MethodDescriptor;
import org.teavm.model.MethodHolder;
import org.teavm.model.ValueType;
import org.teavm.model.emit.ProgramEmitter;
import org.teavm.vm.spi.TeaVMHost;
import org.teavm.vm.spi.TeaVMPlugin;

/**
 * no-java-newprog: TeaVM 0.14.1's java.lang.System has no exit(int) (javap of teavm-classlib's TSystem), and ModC
 * calls System.exit(3) when a module is not compilable (ModC.java:199). This adds the JDK's System.exit(int) as
 * Runtime.getRuntime().exit(status) — the JDK's own definition — over the chicory spike's TRuntime patch, which
 * makes exit on C the C library's exit (sister-patches/fork/classlib/.../TRuntime.java). Loaded by TeaVM's
 * ServiceLoader from META-INF/services/org.teavm.vm.spi.TeaVMPlugin on the build's class path.
 */
public final class SystemExit implements TeaVMPlugin, ClassHolderTransformer {
    @Override
    public void install(TeaVMHost host) {
        host.add(this);
    }

    @Override
    public void transformClass(ClassHolder cls, ClassHolderTransformerContext context) {
        if (!cls.getName().equals("java.lang.System")) {
            return;
        }
        MethodDescriptor desc = new MethodDescriptor("exit", ValueType.INTEGER, ValueType.VOID);
        if (cls.getMethod(desc) != null) {
            return;
        }
        MethodHolder m = new MethodHolder(desc);
        m.setLevel(AccessLevel.PUBLIC);
        m.getModifiers().add(ElementModifier.STATIC);
        ProgramEmitter pe = ProgramEmitter.create(m, context.getHierarchy());
        pe.invoke("java.lang.Runtime", "getRuntime", ValueType.object("java.lang.Runtime"))
                .invokeVirtual("exit", ValueType.VOID, pe.var(1, ValueType.INTEGER));
        pe.exit();
        cls.addMethod(m);
    }
}
