package ejt.slice;

import java.util.Set;
import org.teavm.model.MethodReference;
import org.teavm.model.ValueType;

/**
 * The object model of the code endive's JIT (run.endive 1.2.0, MachineFactoryCompiler) generates, as the slice lowers
 * it. A generated wasm function is {@code static <ret> func_N(<wasm params>..., Memory, Instance)} in
 * {@code run.endive.$gen.CompiledMachineFuncGroup_K}; its body is int/long/float/double code calling static helpers
 * in {@code CompiledMachineShaded} and {@code run.endive.runtime.OpcodeImpl}, and other {@code func_M}.
 *
 * <p>Lowering, runner-neutral (plain wasm imports any runner can bind):
 * <ul>
 * <li>{@code Memory} and {@code Instance} are erased. In generated code they are always the function's own (single)
 *     memory and instance, passed straight through, so they carry no value: a variable of either type may only be a
 *     parameter, passed on, or the receiver of a lowered call. Anything else is refused.
 * <li>{@code Memory}'s accessors become loads and stores on the imported memory {@code env.memory}: wasm's bounds
 *     check traps where endive's {@code Memory} throws its out-of-bounds exception. {@code pages()} is
 *     {@code memory.grow 0} (it returns the current size), rendered as {@code memory.size}
 *     (MethodSlice.pagesAsMemorySize). Addresses are the int that {@code Shaded.getAddr} computes,
 *     compiled from its body, so negative ones trap on both sides for memories under 2 GiB (endive's limit too).
 *     The import is a shared memory, as VS's modules have (threads), with limits [0, 65536 pages]: plain accesses
 *     are plain on both sides, and linking to an unshared memory fails rather than changing what an atomic means.
 * <li>{@code Memory.atomic*} becomes a call to the imported {@code env.atomic.<name>} with the same parameters:
 *     TeaVM 0.14.1's wasm model has no atomic ops, so the host does the atomic access on the same memory (endive:
 *     the same {@code Memory.atomic*}). The alignment trap stays in the compiled {@code Shaded} wrapper.
 * <li>{@code Shaded.readGlobal(k, instance)} / {@code writeGlobal(v, k, instance)} become calls to the imported
 *     {@code env.global_get(i32) -> i64} / {@code env.global_set(i64, i32)}: the same raw-long cell endive reads with
 *     {@code instance.global(k).getValue()}.
 * <li>{@code Shaded.checkInterruption()} becomes a call to the imported {@code env.interrupt()}: the host's poll
 *     (endive throws when the Java thread is interrupted; a host may trap or do nothing).
 * <li>Another generated function {@code func_M} becomes the imported function {@code f.func_M} with the wasm
 *     parameters only; the host binds it to the tier that runs {@code M}. Recursion of the hot method stays internal.
 * <li>{@code throw throwTrapException()} and {@code throw new <trap>(<constants>)} become {@code unreachable}: in the
 *     generated code nothing catches them (try/catch is refused), so they end the wasm call as a trap.
 * <li>{@code Shaded.memCopyWorkaround} reads as false. It only picks how {@code Shaded.i32_ge_u}/{@code i32_lt_u}
 *     reach {@code OpcodeImpl.I32_GE_U}/{@code I32_LT_U}: through {@code MemCopyWorkaround}'s lambdas, which after
 *     its warm-up loop are exactly those two methods (a HotSpot profile-pollution workaround), so the value is the same.
 * </ul>
 * Lowered: {@code Memory.copy} and {@code Memory.fill} become wasm {@code memory.copy}/{@code memory.fill} on the import
 * (endive checks both ranges with int bounds before writing; under 2 GiB that is wasm's trap rule, see SliceLowering).
 * Not lowered (refused, the method stays in endive's tier): {@code memory.grow/init} (memory.init needs the program's
 * own passive segments, so it would be a host import; not yet exercised by a unit that compiles), wasm exceptions
 * ({@code WasmException}, try/catch), host imports ({@code Instance.imports}), tables and indirect calls.
 */
final class EndiveModel {
    static final String MEMORY = "run.endive.runtime.Memory";
    static final String INSTANCE = "run.endive.runtime.Instance";
    static final String SHADED = "run.endive.$gen.CompiledMachineShaded";
    static final String GEN_PACKAGE = "run.endive.$gen.";

    // Shaded statics lowered at the call
    static final String CHECK_INTERRUPTION = SHADED + ".checkInterruption()V";
    static final String READ_GLOBAL = SHADED + ".readGlobal(ILrun/endive/runtime/Instance;)J";
    static final String WRITE_GLOBAL = SHADED + ".writeGlobal(JILrun/endive/runtime/Instance;)V";
    static final String THROW_TRAP = SHADED + ".throwTrapException()Ljava/lang/RuntimeException;";
    static final String MEM_COPY_WORKAROUND = "memCopyWorkaround";

    // exceptions that endive raises as a wasm trap (never caught by generated code)
    static final Set<String> TRAPS = Set.of("run.endive.runtime.WasmRuntimeException",
            "run.endive.runtime.TrapException", "run.endive.wasm.InvalidException");

    private EndiveModel() {
    }

    static String key(MethodReference m) {
        return m.getClassName() + "." + m.getName() + m.getDescriptor().signatureToString();
    }

    static boolean erased(ValueType type) {
        if (!(type instanceof ValueType.Object)) {
            return false;
        }
        String name = ((ValueType.Object) type).getClassName();
        return name.equals(MEMORY) || name.equals(INSTANCE);
    }

    /** A call the lowering handles itself: Memory accessors, the Shaded boundary helpers, pure java.lang statics. */
    static boolean intrinsic(MethodReference m) {
        String key = key(m);
        return m.getClassName().equals(MEMORY) || key.equals(CHECK_INTERRUPTION) || key.equals(READ_GLOBAL)
                || key.equals(WRITE_GLOBAL) || key.equals(THROW_TRAP) || JavaLang.handles(key);
    }

    /** Another endive-generated wasm function: an import of the slice module. */
    static boolean generatedFunction(MethodReference m) {
        if (!m.getClassName().startsWith(GEN_PACKAGE) || !m.getName().startsWith("func_")) {
            return false;
        }
        ValueType[] params = m.getParameterTypes();
        int n = params.length;
        return n >= 2 && params[n - 2].isObject(MEMORY) && params[n - 1].isObject(INSTANCE);
    }
}
