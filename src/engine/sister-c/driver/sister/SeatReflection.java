package sister;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import org.teavm.classlib.ReflectionContext;
import org.teavm.classlib.ReflectionSupplier;
import org.teavm.model.ClassReader;
import org.teavm.model.FieldReader;
import org.teavm.model.MethodDescriptor;
import org.teavm.model.MethodReader;

/**
 * What the seat's Java finds by reflection. TeaVM keeps a member for java.lang.reflect only when a supplier names it, and
 * names none itself, so a library that reads an object by its fields (gson) finds none. Here a class outside the JDK keeps
 * its fields and its constructors, and one the program names (the seat's class list, -Dsister.listed) its methods too;
 * TeaVM still compiles only those whose class reaches a reflective call. A class is found by its name (Class.forName) once
 * the seat holds it.
 */
public final class SeatReflection implements ReflectionSupplier {
    private final Set<String> listed = new HashSet<>();

    public SeatReflection() throws IOException {
        String at = System.getProperty("sister.listed");
        if (at != null) {
            for (String l : Files.readAllLines(Path.of(at), StandardCharsets.UTF_8)) {
                listed.add(l.replaceAll("#.*", "").replace("?", "").trim());
            }
        }
    }

    // the seat's own classes and TeaVM's runtime are no library's to look into
    private static boolean outside(String c) {
        return c.startsWith("java.") || c.startsWith("javax.") || c.startsWith("jdk.") || c.startsWith("sun.")
                || c.startsWith("org.teavm.") || c.startsWith("SisterSeat") || c.startsWith("SeatDispatch");
    }

    @Override
    public Collection<String> getAccessibleFields(ReflectionContext context, String name) {
        ClassReader c = outside(name) ? null : context.getClassSource().get(name);
        List<String> out = new ArrayList<>();
        if (c != null) {
            for (FieldReader f : c.getFields()) {
                out.add(f.getName());
            }
        }
        return out;
    }

    @Override
    public Collection<MethodDescriptor> getAccessibleMethods(ReflectionContext context, String name) {
        ClassReader c = outside(name) ? null : context.getClassSource().get(name);
        List<MethodDescriptor> out = new ArrayList<>();
        if (c != null) {
            for (MethodReader m : c.getMethods()) {
                if (m.getName().equals("<init>") || listed.contains(name) && !m.getName().equals("<clinit>")) {
                    out.add(m.getDescriptor());
                }
            }
        }
        return out;
    }

    @Override
    public boolean isClassFoundByName(ReflectionContext context, String name) {
        return !outside(name);
    }
}
