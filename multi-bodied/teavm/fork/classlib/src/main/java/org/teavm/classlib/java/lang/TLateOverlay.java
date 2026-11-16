/*
 *  Lane U open world (C2 G2.4). Licensed under the Apache License, Version 2.0.
 */
package org.teavm.classlib.java.lang;

import java.util.function.Function;
import org.teavm.classlib.java.lang.reflect.TConstructor;
import org.teavm.classlib.java.lang.reflect.TExecutable;
import org.teavm.classlib.java.lang.reflect.TField;
import org.teavm.classlib.java.lang.reflect.TMethod;
import org.teavm.runtime.reflect.ClassInfo;

/**
 * The classlib side of run-time (late) classes: a pool class, compiled into the
 * image with its own ClassInfo and Class object, is rebadged at run time as the class
 * the in-image Clojure compiler just defined (name, superclass, interfaces, the full
 * supertype set isAssignableFrom/isInstance answer from, and reflective members whose
 * shape is carried in place of MethodInfo). Signatures are Object-typed so callers
 * outside the classlib (spike.late) can use it against java.lang.Class. Mapped to
 * java.lang.LateOverlay; StubPlugin points spike.late's references there (they are compiled
 * against this T-name, and TeaVM renames references only inside the mapped hierarchy).
 */
public final class TLateOverlay {
    private TLateOverlay() {
    }

    /** Reflective Method.invoke / Constructor.newInstance on late members: {member, receiver-or-null, args}. */
    static Function<Object[], Object> invoker;

    @SuppressWarnings("unchecked")
    public static void setInvoker(Object f) {
        invoker = (Function<Object[], Object>) f;
    }

    public static void rebadge(Object cls, String name, Object sup, Object[] ifaces, Object[] supers, int mods) {
        var is = new TClass<?>[ifaces.length];
        for (var i = 0; i < is.length; ++i) {
            is[i] = (TClass<?>) ifaces[i];
        }
        var ss = new TClass<?>[supers.length];
        for (var i = 0; i < ss.length; ++i) {
            ss[i] = (TClass<?>) supers[i];
        }
        TClass.lateRebadge((TClass<?>) cls, name, (TClass<?>) sup, is, ss, mods);
    }

    public static Object method(Object decl, String name, Object[] params, Object ret, int mods) {
        var ps = new TClass<?>[params.length];
        for (var i = 0; i < ps.length; ++i) {
            ps[i] = (TClass<?>) params[i];
        }
        return TMethod.late((TClass<?>) decl, name, ps, (TClass<?>) ret, mods);
    }

    public static Object ctor(Object decl, Object[] params, int mods) {
        var ps = new TClass<?>[params.length];
        for (var i = 0; i < ps.length; ++i) {
            ps[i] = (TClass<?>) params[i];
        }
        return TConstructor.late((TClass<?>) decl, ps, mods);
    }

    public static void members(Object cls, Object[] methods, Object[] ctors) {
        var ms = new TMethod[methods.length];
        for (var i = 0; i < ms.length; ++i) {
            ms[i] = (TMethod) methods[i];
        }
        var cs = new TConstructor<?>[ctors.length];
        for (var i = 0; i < cs.length; ++i) {
            cs[i] = (TConstructor<?>) ctors[i];
        }
        TClass.lateMembers((TClass<?>) cls, ms, cs);
    }

    public static Object field(Object decl, String name, Object type, int mods) {
        return TField.late((TClass<?>) decl, name, (TClass<?>) type, mods);
    }

    public static void fields(Object cls, Object[] fields) {
        var fs = new TField[fields.length];
        for (var i = 0; i < fs.length; ++i) {
            fs[i] = (TField) fields[i];
        }
        TClass.lateFields((TClass<?>) cls, fs);
    }

    public static void setFieldData(Object field, Object data) {
        ((TField) field).lateData = data;
    }

    public static Object fieldData(Object field) {
        return ((TField) field).lateData;
    }

    /** Field.get / Field.set on a late field: {field, receiver, null} / {field, receiver, {value}} */
    public static Object fieldGet(TField f, Object obj) {
        if (invoker == null) {
            throw new UnsupportedOperationException("late: no reflective invoker installed");
        }
        return invoker.apply(new Object[] { f, obj, null });
    }

    public static void fieldSet(TField f, Object obj, Object value) {
        if (invoker == null) {
            throw new UnsupportedOperationException("late: no reflective invoker installed");
        }
        invoker.apply(new Object[] { f, obj, new Object[] { value } });
    }

    // ---- census members (Lane U): the base members the contract census names, for classes whose
    // reflection metadata does not carry them. The in-image Clojure Compiler resolves interop
    // ((. clojure.lang.Var (pushThreadBindings m)), RT, Numbers, Util, ...) through Class.getMethods /
    // getConstructors / getField at compile time; the late module then reaches the member through
    // its bridge, and a reflective invoke goes through the same bridge (spike.late.Late).
    static Function<Object, Object[]> members;
    static boolean booting;

    @SuppressWarnings("unchecked")
    public static void setMemberSupplier(Object f) {
        members = (Function<Object, Object[]>) f;
    }

    /** body replaced by StubPlugin with spike.late.Late.init() when the late compiler is in the image */
    static void boot() {
    }

    /** pin14: the array class of {@code c} (any item type, any depth: the image builds array classes on demand). */
    public static Class<?> arrayOf(Class<?> c) {
        if (c == void.class) {
            throw new IllegalArgumentException("void[]");
        }
        return (Class<?>) (Object) ((TClass<?>) (Object) c).getClassInfo().arrayType().classObject();
    }

    /**
     * pin14: Class.forName of an array binary name ("[I", "[[Ljava.lang.String;", ...), as the JVM reads it:
     * 1..255 dimensions, then a primitive letter (not V) or L binary-name ; with dots. The element class comes
     * from {@code elem} (null when unknown). Returns null when {@code name} is not a well-formed array name
     * or its element is unknown; the caller throws ClassNotFoundException(name) then.
     */
    public static Class<?> arrayClass(String name, Function<String, Class<?>> elem) {
        if (name == null || name.isEmpty() || name.charAt(0) != '[') {
            return null;
        }
        int dims = 0;
        while (dims < name.length() && name.charAt(dims) == '[') {
            ++dims;
        }
        if (dims > 255 || dims == name.length()) {
            return null;
        }
        String rest = name.substring(dims);
        Class<?> c;
        if (rest.length() == 1) {
            switch (rest.charAt(0)) {
                case 'Z': c = boolean.class; break;
                case 'B': c = byte.class; break;
                case 'C': c = char.class; break;
                case 'S': c = short.class; break;
                case 'I': c = int.class; break;
                case 'J': c = long.class; break;
                case 'F': c = float.class; break;
                case 'D': c = double.class; break;
                default: return null;
            }
        } else {
            if (rest.charAt(0) != 'L' || rest.charAt(rest.length() - 1) != ';' || rest.length() < 3) {
                return null;
            }
            String en = rest.substring(1, rest.length() - 1);
            if (en.indexOf('/') >= 0 || en.indexOf('[') >= 0 || en.indexOf(';') >= 0) {
                return null;
            }
            c = elem.apply(en);
            if (c == null || c.isPrimitive()) {
                return null;
            }
        }
        for (int i = 0; i < dims; ++i) {
            c = arrayOf(c);
        }
        return c;
    }

    static Object[] census(TClass<?> c) {
        if (members == null && !booting) {
            booting = true;
            try {
                boot();
            } finally {
                booting = false;
            }
        }
        if (members == null || c.isLate() || c.isPrimitive() || c.isArray()) {
            return null;
        }
        return members.apply(c);
    }

    static boolean sameParams(TClass<?>[] a, TClass<?>[] b) {
        if (a.length != b.length) {
            return false;
        }
        for (var i = 0; i < a.length; ++i) {
            if (a[i] != b[i]) {
                return false;
            }
        }
        return true;
    }

    public static TMethod[] mergeMethods(TClass<?> c, TMethod[] have) {
        var cs = census(c);
        if (cs == null || cs[0] == null) {
            return have;
        }
        // pin13 (C2 G2.8): a census entry wins over the image's own metadata entry for the same member. The census
        // entry calls through a compiled bridge; the native entry has a caller only if the member was marked
        // reflectable at build time, and calling one without (seen: MethodType.methodType from a :clj branch)
        // traps on a null caller.
        have = have.clone();
        var add = new java.util.ArrayList<TMethod>();
        for (var o : (Object[]) cs[0]) {
            var m = (TMethod) o;
            var dup = false;
            for (var i = 0; i < have.length; ++i) {
                var h = have[i];
                if (h.getName().equals(m.getName()) && sameParams(h.getParameterTypes(), m.getParameterTypes())) {
                    dup = true;
                    have[i] = m;
                    break;
                }
            }
            if (!dup) {
                add.add(m);
            }
        }
        if (add.isEmpty()) {
            return have;
        }
        var r = new TMethod[have.length + add.size()];
        System.arraycopy(have, 0, r, 0, have.length);
        for (var i = 0; i < add.size(); ++i) {
            r[have.length + i] = add.get(i);
        }
        return r;
    }

    @SuppressWarnings({ "rawtypes", "unchecked" })
    public static TConstructor[] mergeConstructors(TClass<?> c, TConstructor[] have) {
        var cs = census(c);
        if (cs == null || cs[1] == null) {
            return have;
        }
        have = have.clone();   // pin13: census wins on a duplicate, as in mergeMethods
        var add = new java.util.ArrayList<TConstructor>();
        for (var o : (Object[]) cs[1]) {
            var m = (TConstructor) o;
            var dup = false;
            for (var i = 0; i < have.length; ++i) {
                if (sameParams(have[i].getParameterTypes(), m.getParameterTypes())) {
                    dup = true;
                    have[i] = m;
                    break;
                }
            }
            if (!dup) {
                add.add(m);
            }
        }
        if (add.isEmpty()) {
            return have;
        }
        var r = new TConstructor[have.length + add.size()];
        System.arraycopy(have, 0, r, 0, have.length);
        for (var i = 0; i < add.size(); ++i) {
            r[have.length + i] = add.get(i);
        }
        return r;
    }

    public static TField[] mergeFields(TClass<?> c, TField[] have) {
        var cs = census(c);
        if (cs == null || cs[2] == null) {
            return have;
        }
        var add = new java.util.ArrayList<TField>();
        for (var o : (Object[]) cs[2]) {
            var f = (TField) o;
            var dup = false;
            for (var h : have) {
                if (h.getName().equals(f.getName())) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                add.add(f);
            }
        }
        if (add.isEmpty()) {
            return have;
        }
        var r = new TField[have.length + add.size()];
        System.arraycopy(have, 0, r, 0, have.length);
        for (var i = 0; i < add.size(); ++i) {
            r[have.length + i] = add.get(i);
        }
        return r;
    }

    /**
     * pin17: a Class of its own for a run-time fn class: a fresh ClassInfo whose fields are the host's
     * (spike.late.LateFn, or LateRestFn when {@code rest}) and a copy of the host's vtable whose class
     * slot is that ClassInfo. Intrinsics (spike.FnClassIntrinsics); the caller rebadges the result.
     */
    public static Object freshFnClass(boolean rest) {
        ClassInfo ci = rest ? cloneLateRestFn() : cloneLateFn();
        return ci.classObject();
    }

    /** pin17: make {@code obj} (a host instance) an instance of {@code cls} (a {@link #freshFnClass}). */
    public static void stamp(Object obj, Object cls) {
        stamp0(obj, ((TClass<?>) cls).getClassInfo());
    }

    private static native ClassInfo cloneLateFn();

    private static native ClassInfo cloneLateRestFn();

    private static native void stamp0(Object obj, ClassInfo ci);

    /** pin17: run-time classes by binary name (spike.late.Late.lookup), for Class.forName from any caller. */
    static Function<String, Object> lateLookup;

    @SuppressWarnings("unchecked")
    public static void setLookup(Object f) {
        lateLookup = (Function<String, Object>) f;
    }

    static TClass<?> lookup(String name) {
        return lateLookup != null ? (TClass<?>) lateLookup.apply(name) : null;
    }

    /** pin18: true in the image (the JVM preflight's stand-in answers false). */
    public static boolean inImage() {
        return true;
    }

    public static boolean isLate(Object cls) {
        return ((TClass<?>) cls).isLate();
    }

    public static void setData(Object member, Object data) {
        ((TExecutable) member).lateData = data;
    }

    public static Object data(Object member) {
        return ((TExecutable) member).lateData;
    }

    public static void setClassData(Object cls, Object data) {
        ((TClass<?>) cls).lateData = data;
    }

    public static Object classData(Object cls) {
        return ((TClass<?>) cls).lateData;
    }

    public static Object invoke(TMethod m, Object obj, Object[] args) {
        if (invoker == null) {
            throw new UnsupportedOperationException("late: no reflective invoker installed");
        }
        return invoker.apply(new Object[] { m, obj, args });
    }

    public static Object construct(TConstructor<?> c, Object[] args) {
        if (invoker == null) {
            throw new UnsupportedOperationException("late: no reflective invoker installed");
        }
        return invoker.apply(new Object[] { c, null, args });
    }
}
