package ejt.nojdk;

import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.TreeSet;
import org.objectweb.asm.Type;
import run.endive.runtime.OpCodeIdentifier;

/**
 * Writes endive's run.endive.compiler.internal.MethodTable (endive patch 0008): the facts the compiler took from
 * reflection (java.lang.reflect.Method by Class.getMethod, and OpcodeImpl's @OpCodeIdentifier annotations), as data.
 * Run on the JVM, over the runtime classes the compiler emits calls to:
 *
 *   GenMethodTable <out MethodTable.java>          write the table
 *   GenMethodTable --check                         exit 1 when the compiled MethodTable differs from reflection
 *
 * A row: key owner | name | descriptor | declaring owner (internal name) | flags (s static, i interface) | opcode.
 */
public final class GenMethodTable {
    static final String[] OWNERS = {
        "run.endive.compiler.internal.Shaded",
        "run.endive.runtime.Instance",
        "run.endive.runtime.TableInstance",
        "run.endive.runtime.WasmException",
        "run.endive.runtime.internal.CompilerInterpreterMachine",
        "run.endive.wasm.types.Value",
        "run.endive.runtime.OpcodeImpl",
    };

    private GenMethodTable() {
    }

    static List<String> rows() throws Exception {
        var rows = new TreeSet<String>();
        for (String o : OWNERS) {
            Class<?> owner = Class.forName(o);
            for (Method m : owner.getMethods()) {
                if (!m.getDeclaringClass().getName().startsWith("run.endive.")) {
                    continue;
                }
                // what getMethod(name, params) gives (the most specific return among bridges)
                Method g = owner.getMethod(m.getName(), m.getParameterTypes());
                rows.add(row(o, g, opcode(g)));
            }
            for (Method m : owner.getDeclaredMethods()) {
                if (Modifier.isStatic(m.getModifiers()) && m.isAnnotationPresent(OpCodeIdentifier.class)
                        && !Modifier.isPublic(m.getModifiers())) {
                    rows.add(row(o, m, opcode(m)));
                }
            }
        }
        // one method per (owner, opcode): intrinsify took the first; refuse ambiguity
        var seen = new TreeSet<String>();
        for (String r : rows) {
            String[] f = r.split("\\|", -1);
            if (!f[5].isEmpty() && !seen.add(f[0] + "#" + f[5])) {
                throw new IllegalStateException("two methods for opcode " + f[5] + " in " + f[0]);
            }
        }
        return new ArrayList<>(rows);
    }


    // the JDK types endive's generated code and its runtime name beside the run.endive.* classes
    static final String[] JDK_TYPES = {
        "java.lang.Object", "java.lang.String", "java.lang.Long", "java.lang.Integer", "java.lang.Float",
        "java.lang.Double", "java.lang.Short", "java.lang.Byte", "java.lang.Character", "java.lang.Boolean",
        "java.lang.Number", "java.lang.Throwable", "java.lang.Exception", "java.lang.RuntimeException",
        "java.lang.Error", "java.lang.StackOverflowError", "java.lang.ArithmeticException",
        "java.lang.ArrayIndexOutOfBoundsException", "java.lang.IndexOutOfBoundsException",
        "java.lang.NullPointerException", "java.lang.ClassCastException", "java.lang.IllegalArgumentException",
        "java.lang.IllegalStateException", "java.lang.UnsupportedOperationException", "java.lang.OutOfMemoryError",
        "java.lang.VirtualMachineError", "java.lang.InterruptedException",
    };

    /**
     * The class hierarchy ASM's frame computation asks about (ClassWriter.getCommonSuperClass): every class of
     * endive's runtime and wasm jars and the compiler's Shaded, the JDK types above, and every supertype of them.
     * A row: internal name | super internal name ("" for Object and interfaces' none) | direct interfaces (,) | flags (i interface).
     */
    static List<String> types(String... jars) throws Exception {
        var names = new TreeSet<String>(List.of(JDK_TYPES));
        names.add("run.endive.compiler.internal.Shaded");
        for (String jar : jars) {
            try (var z = new java.util.zip.ZipFile(jar)) {
                for (var e : java.util.Collections.list(z.entries())) {
                    String n = e.getName();
                    if (n.endsWith(".class") && !n.equals("module-info.class") && !n.startsWith("META-INF/")) {
                        names.add(n.substring(0, n.length() - 6).replace('/', '.'));
                    }
                }
            }
        }
        var rows = new TreeSet<String>();
        var todo = new java.util.ArrayDeque<Class<?>>();
        for (String n : names) {
            todo.add(Class.forName(n, false, GenMethodTable.class.getClassLoader()));
        }
        var done = new java.util.HashSet<Class<?>>();
        while (!todo.isEmpty()) {
            Class<?> c = todo.poll();
            if (c.isArray() || c.isPrimitive() || !done.add(c)) {
                continue;
            }
            var ifs = new StringBuilder();
            for (Class<?> i : c.getInterfaces()) {
                ifs.append(ifs.length() == 0 ? "" : ",").append(Type.getInternalName(i));
                todo.add(i);
            }
            if (c.getSuperclass() != null) {
                todo.add(c.getSuperclass());
            }
            rows.add(Type.getInternalName(c) + "|" + (c.getSuperclass() == null ? "" : Type.getInternalName(c.getSuperclass()))
                    + "|" + ifs + "|" + (c.isInterface() ? "i" : ""));
        }
        return new ArrayList<>(rows);
    }
    static String opcode(Method m) {
        return Modifier.isStatic(m.getModifiers()) && m.isAnnotationPresent(OpCodeIdentifier.class)
                ? m.getAnnotation(OpCodeIdentifier.class).value().name()
                : "";
    }

    static String row(String keyOwner, Method m, String opcode) {
        String flags = (Modifier.isStatic(m.getModifiers()) ? "s" : "") + (m.getDeclaringClass().isInterface() ? "i" : "");
        return keyOwner + "|" + m.getName() + "|" + Type.getMethodDescriptor(m) + "|"
                + Type.getInternalName(m.getDeclaringClass()) + "|" + flags + "|" + opcode;
    }

    static boolean same(String what, String[] have, List<String> want) {
        List<String> got = List.of(have);
        if (got.equals(want)) {
            System.out.println("MethodTable." + what + " ok: " + want.size() + " rows equal to reflection");
            return true;
        }
        System.out.println("MethodTable." + what + " STALE: " + got.size() + " rows compiled, " + want.size() + " by reflection");
        for (String r : want) {
            if (!got.contains(r)) {
                System.out.println("  missing " + r);
            }
        }
        for (String r : got) {
            if (!want.contains(r)) {
                System.out.println("  extra   " + r);
            }
        }
        return false;
    }

    static String[] field(String name) throws Exception {
        var f = Class.forName("run.endive.compiler.internal.MethodTable").getDeclaredField(name);
        f.setAccessible(true);
        return (String[]) f.get(null);
    }

    static void array(StringBuilder sb, String name, List<String> rows) {
        sb.append("    static final String[] ").append(name).append(" = {\n");
        for (String r : rows) {
            sb.append("        \"").append(r).append("\",\n");
        }
        sb.append("    };\n\n");
    }

    /** GenMethodTable <out MethodTable.java> <runtime.jar> <wasm.jar> | GenMethodTable --check <runtime.jar> <wasm.jar> */
    public static void main(String[] args) throws Exception {
        List<String> rows = rows();
        List<String> types = types(args[1], args[2]);
        if (args[0].equals("--check")) {
            boolean ok = same("ROWS", field("ROWS"), rows) & same("TYPES", field("TYPES"), types);
            System.exit(ok ? 0 : 1);
        }
        var sb = new StringBuilder();
        sb.append("package run.endive.compiler.internal;\n\n");
        sb.append("/**\n * GENERATED by ejt.nojdk.GenMethodTable (valuescript spike/endive-jit-teavm/nojdk) from the runtime\n");
        sb.append(" * classes by reflection, on the JVM. Do not edit: regenerate; `GenMethodTable --check` fails when it\n");
        sb.append(" * is stale. ROWS is read by {@link MethodRef}, TYPES by {@link TableClassWriter}.\n */\n");
        sb.append("final class MethodTable {\n");
        array(sb, "ROWS", rows);
        array(sb, "TYPES", types);
        sb.append("    private MethodTable() {}\n}\n");
        try (OutputStream o = new FileOutputStream(args[0])) {
            o.write(sb.toString().getBytes(StandardCharsets.UTF_8));
        }
        System.out.println("GenMethodTable: " + rows.size() + " method rows, " + types.size() + " type rows -> " + args[0]);
    }
}
