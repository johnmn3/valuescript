/*
 *  Track B (spike/endive-jit-teavm) addition to TeaVM 0.14.1, Apache-2.0 like the file it serves.
 */
package org.teavm.vm.spi;

import java.util.HashMap;
import java.util.Map;
import java.util.function.Supplier;

/**
 * Compile-time classes by name, for a TeaVM that is itself a TeaVM image (TeaVM compiled to wasm). TeaVM creates
 * dependency plugins with Class.forName + newInstance; an image has no class loading, so the embedder registers
 * each plugin's constructor here and DependencyAnalyzer asks this table first. On the JVM nothing is registered
 * and TeaVM behaves exactly as released.
 */
public final class CompileTimeClasses {
    private static final Map<String, Supplier<?>> TABLE = new HashMap<>();

    private CompileTimeClasses() {
    }

    public static void register(String className, Supplier<?> constructor) {
        TABLE.put(className, constructor);
    }

    public static Object create(String className) {
        Supplier<?> s = TABLE.get(className);
        return s != null ? s.get() : null;
    }
}
