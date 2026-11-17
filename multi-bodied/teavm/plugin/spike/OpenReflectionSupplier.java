package spike;

import java.util.ArrayList;
import java.util.Collection;
import java.util.List;
import org.teavm.classlib.ReflectionContext;
import org.teavm.classlib.ReflectionSupplier;
import org.teavm.model.ClassReader;
import org.teavm.model.FieldReader;
import org.teavm.model.MethodDescriptor;
import org.teavm.model.MethodReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

// C0 fix: the pipeline registered no ReflectionSupplier at all, so TeaVM's
// ReflectionDependencyListener computed an empty reflectable set for every
// class and Class.getMethods()/getFields() returned empty arrays body-wide
// (String.getMethods().length == 0; Clojure's Reflector could resolve no
// method and fell through to a field lookup that threw). TeaVM loads
// suppliers via ServiceLoader (META-INF/services/
// org.teavm.classlib.ReflectionSupplier, registered alongside this class).
//
// Policy: a class's declared methods and fields are reflectable. That is the
// JDK's own contract for getDeclaredMethods/getDeclaredFields; the public,
// inheritance-aware views (getMethods/getFields) are assembled by the
// classlib at run time from this metadata. The closed world still bounds the
// cost: metadata is emitted only for classes whose Class object actually
// flows into a reflection query during dependency analysis.
//
// R1 NAMED-PACKAGE SCOPE (2026-11-13, Lane G; the operator's route
// after the widening base-compare walled — history below): the reflectable
// scope is a NAMED PACKAGE SET, defined once in NAMED_PACKAGES below,
// plus the retained CLJ_DATA class list. A class is reflectable iff
// it is not a $$ synthetic, and either it is in CLJ_DATA or its
// package (any $-inner suffix stripped — data inner classes ride
// their outer class's package) is in NAMED_PACKAGES. Nothing else:
// no prefix rules, no category exclusions — the set is the policy,
// and the build's REFLECT-CENSUS lines must cover exactly the
// consulted classes this policy admits. The census is the gate.
//
// How the set was chosen (census-priced BEFORE building; instrument:
// a counting variant of this supplier over the SIS-1 probe programme
// — for every class the build's reflection queries consult, the
// methods/ctors a full-scope answer would return; 5,809 classes /
// 33,063 methods consulted in all):
//   - The old measured-middle scope (java.lang.* + CLJ_DATA,
//     ~2,346 answered methods) built clean at a 4g heap (the SIS-1
//     falsifier build) but left java.util.ArrayList at declared=0 —
//     the falsifier FAIL that started R1.
//   - The exclusion-base-compare widenings all died in dependency analysis
//     on the fleet's 15 GB box: full scope (33,063 answered methods)
//     OOM at 6g/10g; step 2 (~25,486) GC-thrash at 10g; step 3
//     (17,122) thrash at 10g and at 12g under OPT=2 and OPT=1.
//     Reflective retention is reachability: every answered method is
//     an analysis root, and its transitive closure is the real cost.
//   - The named set below (TIER 1, core) prices at 687 consulted
//     classes / 6,526 methods / 895 ctors on the probe programme,
//     plus CLJ_DATA's 28 classes / 976 methods / 48 ctors — 7,502
//     answered methods in all, ~44% of the step-3 volume that
//     thrashed at 12g. It is the JDK surface a Clojure library
//     realistically reflects over: collections (java.util —
//     ArrayList), concurrency, io, math (BigDecimal/BigInteger),
//     time, the reflection API itself, and java.lang as the original
//     base. The separately priced TIER 2 (java.util.stream + its
//     impl packages, java.util.regex, java.nio.*, java.net,
//     java.text, java.util.jar/logging/random, java.security —
//     620 classes / 4,205 methods / 670 ctors) joins NAMED_PACKAGES
//     only when a build carrying it has completed; until then it is
//     priced, named, and OUT.
//   - Named exclusions (priced in the lane record): clojure.lang
//     wholesale (777 classes / 4,238 methods — the CLJ_DATA data
//     classes below are the retained surface), the clojure.*
//     namespace classes (invoked through the Var machinery, not
//     reflection), org.threeten.bp.* (a library, not JDK surface),
//     the javax.swing/java.awt/java.beans/java.sql periphery, and
//     org.teavm.* / JDK-internal packages (never user surface).
public class OpenReflectionSupplier implements ReflectionSupplier {
    // The named package set — defined ONCE, here. reflectable()
    // reads it; the build's REFLECT-CENSUS check compares the covered
    // set against it. Tier 1 only; tier 2 is priced and named in the header note, and is not in this list.
    // java.time / java.time.chrono / java.time.temporal / java.time.format
    // were dropped from TIER 1: mini Main, the U preflights, and a grep of
    // cohost/clojure in-image sources do not use them (#inst / print stay
    // on java.util.Date). java.util.zip is kept: basecompare.domain SCAN uses
    // eve.journal-file's CRC32, and route2.body reflectively constructs
    // java.util.zip.CRC32 (FALSIFY-CRC32 / PEER-LIB-B).
    private static final java.util.Set<String> NAMED_PACKAGES = java.util.Set.of(
            "java.lang", "java.lang.reflect", "java.lang.invoke",
            "java.lang.ref", "java.lang.annotation", "java.util",
            "java.util.concurrent", "java.util.concurrent.atomic", "java.util.concurrent.locks",
            "java.util.function", "java.util.zip", "java.io",
            "java.math");

    // Scope (retained from the pre-widening policy): the clojure.lang
    // DATA classes user code reflects on, as an explicit class list —
    // clojure.lang wholesale is not in the named set (Compiler/RT/AFn
    // carry thousands of methods between them; the data classes are
    // the serving surface, PersistentVector among them).
    private static final java.util.Set<String> CLJ_DATA = java.util.Set.of(
            "clojure.lang.PersistentVector", "clojure.lang.PersistentArrayMap",
            "clojure.lang.PersistentHashMap", "clojure.lang.PersistentList",
            "clojure.lang.PersistentQueue", "clojure.lang.PersistentTreeMap",
            "clojure.lang.PersistentHashSet", "clojure.lang.LazySeq",
            "clojure.lang.ASeq", "clojure.lang.Cons", "clojure.lang.Keyword",
            "clojure.lang.Symbol", "clojure.lang.Var", "clojure.lang.Namespace",
            "clojure.lang.Atom", "clojure.lang.Ref", "clojure.lang.Agent",
            "clojure.lang.Numbers", "clojure.lang.Ratio", "clojure.lang.BigInt",
            "clojure.lang.StringSeq", "clojure.lang.ArraySeq",
            "clojure.lang.ChunkedCons", "clojure.lang.Counted",
            "clojure.lang.ExceptionInfo", "clojure.lang.MapEntry",
            "clojure.lang.PersistentVector$Node", "clojure.lang.Tuple");

    // The package a class answers under: its own package, with any
    // $-inner suffix stripped first (java.util.ArrayList$SubList
    // answers as java.util; java.lang.Thread$State as java.lang).
    private static String packageOf(String className) {
        int dollar = className.indexOf('$');
        String outer = dollar >= 0 ? className.substring(0, dollar) : className;
        int dot = outer.lastIndexOf('.');
        return dot >= 0 ? outer.substring(0, dot) : "";
    }

    // Lane U open world (C2 G2.4): with the in-image late compiler present, the
    // clojure.lang INTERFACES are reflectable too. The Clojure compiler gathers a
    // deftype / reify / defrecord's methods with Class.getMethods() over the base
    // interfaces it implements ("Can't define method not in interfaces" otherwise).
    // Interfaces only: their methods are abstract, so the wrappers retain no bodies
    // beyond the implementations dispatch already reaches.
    private static boolean openWorldInterface(ReflectionContext context, String className) {
        if (!className.startsWith("clojure.lang.") || className.contains("$")) {
            return false;
        }
        if (context.getClassSource().get("spike.late.Late") == null) {
            return false;
        }
        ClassReader cls = context.getClassSource().get(className);
        return cls != null && cls.hasModifier(org.teavm.model.ElementModifier.INTERFACE);
    }

    private static boolean reflectable(String className) {
        // Synthetic $$_impl classes (annotation implementations) are not
        // reflection surface: making Retention$$_impl reflectable produced
        // a wasm module Node rejects (type error in its generated info
        // getter) — a backend codegen bug on synthetic classes.
        if (className.contains("$$")) {
            return false;
        }
        // java.lang.Class answers like any other class (Lane V,
        // 2026-11-14). Lane G's exclusion here stood on a fork defect:
        // ReflectionMetadataGenerator emitted callers whose fallthru
        // crossed org.teavm.runtime.reflect.ClassInfo values, which
        // live in a standalone backend structure outside the
        // java.lang.Object hierarchy, so V8 rejected the whole module
        // (java.lang.Class::getClassInfo@caller: expected (ref null
        // <java.lang.Object structure>), got (ref null <ClassInfo
        // structure>)). The generator now refuses exactly the
        // un-crossable members by name at invocation time and emits
        // valid callers for the rest, so the exclusion is removed;
        // Class's priced surface is 34 methods / 1 ctor.
        if (CLJ_DATA.contains(className)) {
            return true;
        }
        return NAMED_PACKAGES.contains(packageOf(className));
    }

    // Generic classes are reflectable as of the R1 pre-step. The exclusion
    // that used to sit here guarded against an upstream defect:
    // ReflectionMetadataGenerator.generateTypeParameters calls
    // GenericTypeParameter.extractAllBounds(), which ran
    // List.of(interfaceBounds) with interfaceBounds == null for parameters
    // without interface bounds (measured: 6 identical NPEs at
    // generateTypeParameters, triggered from java.lang.* scope alone —
    // Class/Comparable/Iterable/ThreadLocal all qualify). That defect is
    // fixed at its locus (org.teavm.model.GenericTypeParameter now
    // normalises a null interface-bounds array to empty — see the fix/
    // overlay and its fork twin), so Class, Enum, ThreadLocal, ArrayList
    // & kin carry full method/constructor metadata like any other class.

    @Override
    public Collection<MethodDescriptor> getAccessibleMethods(ReflectionContext context, String className) {
        if (!reflectable(className) && !openWorldInterface(context, className)) {
            return List.of();
        }
        ClassReader cls = context.getClassSource().get(className);
        if (cls == null) {
            return List.of();
        }
        List<MethodDescriptor> result = new ArrayList<>();
        for (MethodReader method : cls.getMethods()) {
            // The classlib's *LowLevel delegate implementations are private
            // platform hooks (e.g. System.currentTimeMillisLowLevel, whose
            // body calls the @Import-ed currentTimeMillisC): making the
            // delegate itself reflectable links the C-backend import into
            // the WasmGC module. They are never user surface.
            if (method.getName().endsWith("LowLevel")) {
                continue;
            }
            // Native methods have no body the reflection generator can wrap
            // (they are platform intrinsics): making them reflectable produced
            // 50 severe "not annotated with @Import" errors in the probe build.
            if (method.hasModifier(org.teavm.model.ElementModifier.NATIVE)) {
                continue;
            }
            // Backend-substituted methods (@DelegateTo / @GeneratedBy /
            // @Import) are excluded: their model-level body is not the
            // implementation the WasmGC backend emits, and wrapping them
            // dragged the C-backend import teavm_currentTimeMillis into a
            // WasmGC module whose runtime does not provide it
            // (System.currentTimeMillis is the measured case).
            if (hasAnnotation(method, "org.teavm.interop.DelegateTo")
                    || hasAnnotation(method, "org.teavm.interop.Import")
                    || hasAnnotation(method, "org.teavm.backend.javascript.spi.GeneratedBy")) {
                continue;
            }
            // Generic-signature accessors (getTypeParameters, getGeneric*)
            // stay excluded: linking TExecutable.getTypeParameters flips
            // ReflectionMetadataGenerator's needTypeVars on, and the
            // generator then emits type-variable metadata for every generic
            // class in the programme — a size cost this widening does not
            // need (member metadata does not flow through it). The NPE that
            // originally forced this exclusion is fixed (see above), so
            // this is now a measured size choice, revisited only with its
            // own census.
            if (method.getName().equals("getTypeParameters")
                    || method.getName().startsWith("getGeneric")) {
                continue;
            }
            // A method whose body directly calls the TeaVM runtime's
            // native layer (org.teavm.* callees, or the classlib's
            // *LowLevel delegates: Object.cloneLowLevel,
            // System.doArrayCopyLowLevel/gcLowLevel,
            // Runtime.totalMemoryLowLevel, ...) cannot be wrapped by the
            // reflection caller generator: each such method in scope cost
            // severe "not annotated with @Import" errors naming
            // GC/ShadowStack/ExceptionHandling natives (32 with Object in
            // scope, 38 with java.lang.* in scope, 0 with String alone).
            // Those methods stay non-reflectable on this platform; they
            // are the classlib's own platform hooks, not user surface.
            if (callsRuntimeNativeLayer(context, method)) {
                continue;
            }
            // Linkability (Lane G; measured on Build A: 40 of its 51
            // severe diagnostics were reflective wrappers retaining
            // bodies whose referenced members do not resolve in this
            // closed world or are unsupported on this target).
            // Judged transitively from the closure's own bytecode —
            // see linkable().
            if (hasUnsupportedOn(method) || hasJSByRef(method)
                    || !linkable(context, className, method)) {
                continue;
            }
            result.add(method.getDescriptor());
        }
        return result;
    }

    private static boolean hasAnnotation(org.teavm.model.MethodReader method, String type) {
        for (org.teavm.model.AnnotationReader ann : method.getAnnotations().all()) {
            if (ann.getType().equals(type)) {
                return true;
            }
        }
        return false;
    }

    private static boolean callsRuntimeNativeLayer(ReflectionContext context,
            org.teavm.model.MethodReader method) {
        org.teavm.model.ProgramReader program = method.getProgram();
        if (program == null) {
            return false;
        }
        // Lane W v11 (minimal-delta form of the v3 exemption;
        // see apply_fix_w11.py) + Lane W15 carve-out (see
        // apply_fix_w15s.py): the tested method's own
        // reference names its declaring class — at the sole
        // callsite the enumerated methods are that class's
        // declared methods, so no signature change is needed
        // to scope the exemption.
        boolean testedStatic = method.hasModifier(
                org.teavm.model.ElementModifier.STATIC);
        boolean surfaceScope = method.getReference().getClassName()
                .equals("java.lang.Class")
                || method.getReference().getClassName()
                        .equals("java.lang.Object");
        boolean[] found = { false };
        org.teavm.model.instructions.AbstractInstructionReader reader =
                new org.teavm.model.instructions.AbstractInstructionReader() {
                    @Override
                    public void invoke(org.teavm.model.VariableReader receiver,
                            org.teavm.model.VariableReader instance,
                            org.teavm.model.MethodReference ref,
                            java.util.List<? extends org.teavm.model.VariableReader> parameters,
                            org.teavm.model.instructions.InvocationType type) {
                        if ((ref.getClassName().startsWith("org.teavm.")
                                && !(surfaceScope && !testedStatic
                                        && (ref.getClassName().startsWith(
                                                "org.teavm.runtime.reflect.")
                                                || ref.getClassName().equals(
                                                        "org.teavm.runtime.StringInfo"))
                                        // Lane W15: reads only, never
                                        // ClassInfo's instantiation intrinsics
                                        && !ref.getName().equals("newInstance")
                                        && !ref.getName().equals("initializeNewInstance")))
                                || ref.getName().endsWith("LowLevel")) {
                            found[0] = true;
                            return;
                        }
                        // A direct call to an @Import-annotated method makes
                        // this method a platform-hook wrapper (e.g. the
                        // *LowLevel delegates calling currentTimeMillisC).
                        ClassReader calleeCls = context.getClassSource().get(ref.getClassName());
                        if (calleeCls != null) {
                            org.teavm.model.MethodReader callee =
                                    calleeCls.getMethod(ref.getDescriptor());
                            if (callee != null && hasAnnotation(callee, "org.teavm.interop.Import")) {
                                found[0] = true;
                            }
                        }
                    }
                };
        for (org.teavm.model.BasicBlockReader block : program.getBasicBlocks()) {
            block.readAllInstructions(reader);
            if (found[0]) {
                return true;
            }
        }
        return found[0];
    }

    @Override
    public Collection<String> getAccessibleFields(ReflectionContext context, String className) {
        if (!reflectable(className)) {
            return List.of();
        }
        // Field metadata is disabled wholesale for now (measured): the
        // backend's generated field getters are type-wrong for fields
        // whose type is platform/JS-backed — ClassLoader.resources
        // (a ResourceContainer) produced a getter Node's validator
        // rejects ("expected (ref null 4), got externref"), invalidating
        // the whole module. Method metadata (the Clojure interop surface
        // that matters: Reflector resolves methods first) is unaffected.
        // Re-enabling fields needs the backend getter fixed upstream;
        // ClassLoader.resources is the named repro. The widening does
        // NOT lift this: reflective FIELD access stays out of scope
        // until that upstream fix, named here so the boundary is a
        // decision on record, not a discovery.
        if (true) {
            return List.of();
        }
        ClassReader cls = context.getClassSource().get(className);
        if (cls == null) {
            return List.of();
        }
        List<String> result = new ArrayList<>();
        for (FieldReader field : cls.getFields()) {
            result.add(field.getName());
        }
        return result;
    }

    // @JSByRef parameters are not supported in Wasm GC (the backend's
    // own error text). A closure that reaches such a method — measured:
    // org.teavm.jso.typedarrays.*.fromJavaArray, called from the
    // classlib's java.nio JS-backend buffer impls (ByteBufferJsImpl,
    // CharBufferOverTypedArray), retained once Final4's descriptor
    // correction admitted the java.util.zip ByteBuffer overloads —
    // cannot be emitted, so the callee is unlinkable on this target.
    private static boolean hasJSByRef(org.teavm.model.MethodReader method) {
        if (hasAnnotation(method, "org.teavm.jso.JSByRef")) {
            return true;
        }
        org.teavm.model.AnnotationContainerReader[] params = method.getParameterAnnotations();
        if (params == null) {
            return false;
        }
        for (org.teavm.model.AnnotationContainerReader container : params) {
            if (container == null) {
                continue;
            }
            for (org.teavm.model.AnnotationReader ann : container.all()) {
                if (ann.getType().equals("org.teavm.jso.JSByRef")) {
                    return true;
                }
            }
        }
        return false;
    }

    private static boolean hasUnsupportedOn(org.teavm.model.MethodReader method) {
        for (org.teavm.model.AnnotationReader ann : method.getAnnotations().all()) {
            if (!ann.getType().equals("org.teavm.interop.UnsupportedOn")) {
                continue;
            }
            org.teavm.model.AnnotationValue value = ann.getValue("value");
            if (value == null) {
                return true;
            }
            for (org.teavm.model.AnnotationValue item : value.getList()) {
                if ("webassembly-gc".equals(item.getString())) {
                    return true;
                }
            }
        }
        return false;
    }

    // All byte sources for a model class name, from the build JVM's
    // java.class.path entries ONLY, in classpath order: the classlib
    // T-path first, the plain path second. (The context classloader
    // also serves JDK-module resources, which is exactly the phantom
    // channel this must not see — measured: it served
    // java.security.MessageDigest from the host JDK.) The classlib
    // jar and the compiled stubs can carry different classes at the
    // same path; all copies are returned, classpath order preserved.
    // Empty = the class is a JDK-fallback phantom: present in the
    // class source, absent from the build, unemittable.
    private static final java.util.Map<String, java.util.List<byte[]>> BYTES_CACHE =
            new java.util.concurrent.ConcurrentHashMap<>();
    private static java.util.List<Object> CP_ENTRIES;

    private static synchronized java.util.List<Object> cpEntries() {
        if (CP_ENTRIES == null) {
            CP_ENTRIES = new java.util.ArrayList<>();
            String cp = System.getProperty("java.class.path", "");
            for (String entry : cp.split(java.io.File.pathSeparator)) {
                if (entry.isEmpty()) {
                    continue;
                }
                java.io.File f = new java.io.File(entry);
                if (f.isDirectory()) {
                    CP_ENTRIES.add(f);
                } else if (f.isFile()) {
                    try {
                        CP_ENTRIES.add(new java.util.jar.JarFile(f));
                    } catch (Exception e) {
                        // an unreadable entry is not evidence
                    }
                }
            }
        }
        return CP_ENTRIES;
    }

    private static java.util.List<byte[]> classBytesAll(ReflectionContext context, String className) {
        return BYTES_CACHE.computeIfAbsent(className, cn -> {
            java.util.List<byte[]> out = new java.util.ArrayList<>();
            java.util.Set<String> seen = new java.util.HashSet<>();
            String plain = cn.replace('.', '/') + ".class";
            int slash = plain.lastIndexOf('/');
            String pkg = slash >= 0 ? plain.substring(0, slash + 1) : "";
            String simple = slash >= 0 ? plain.substring(slash + 1) : plain;
            int dollar = simple.indexOf('$');
            String outer = dollar >= 0 ? simple.substring(0, dollar) : simple;
            String rest = dollar >= 0 ? simple.substring(dollar) : "";
            String tpath = "org/teavm/classlib/" + pkg + "T" + outer + rest;
            for (String path : new String[] { tpath, plain }) {
                for (Object entry : cpEntries()) {
                    try {
                        if (entry instanceof java.io.File) {
                            java.io.File cf = new java.io.File((java.io.File) entry, path);
                            if (cf.isFile()) {
                                addBytes(out, seen, java.nio.file.Files.readAllBytes(cf.toPath()));
                            }
                        } else if (entry instanceof java.util.jar.JarFile) {
                            java.util.jar.JarFile jar = (java.util.jar.JarFile) entry;
                            java.util.zip.ZipEntry ze = jar.getEntry(path);
                            if (ze != null) {
                                synchronized (jar) {
                                    try (java.io.InputStream in = jar.getInputStream(ze)) {
                                        addBytes(out, seen, in.readAllBytes());
                                    }
                                }
                            }
                        }
                    } catch (Exception e) {
                        // an unreadable entry is not evidence
                    }
                }
            }
            return out;
        });
    }

    // The union byte sources for REFERENCE PARSING (not for the
    // phantom test): classpath copies in order, then any copies the
    // context classloader serves that the classpath scan did not
    // produce. Coverage chooses among them; a class the classpath
    // lacks entirely still parses from the classloader copy when one
    // exists, and its references are then judged — the phantom rule
    // separately keeps JDK-only classes from counting as linkable.
    private static final java.util.Map<String, java.util.List<byte[]>> UNION_CACHE =
            new java.util.concurrent.ConcurrentHashMap<>();

    private static java.util.List<byte[]> classBytesUnion(ReflectionContext context, String className) {
        return UNION_CACHE.computeIfAbsent(className, cn -> {
            java.util.List<byte[]> out = new java.util.ArrayList<>(classBytesAll(context, cn));
            java.util.Set<String> seen = new java.util.HashSet<>();
            for (byte[] b : out) {
                seen.add(b.length + ":" + java.util.Arrays.hashCode(b));
            }
            ClassLoader loader = context.getClassLoader();
            if (loader != null) {
                String plain = cn.replace('.', '/') + ".class";
                int slash = plain.lastIndexOf('/');
                String pkg = slash >= 0 ? plain.substring(0, slash + 1) : "";
                String simple = slash >= 0 ? plain.substring(slash + 1) : plain;
                int dollar = simple.indexOf('$');
                String outer = dollar >= 0 ? simple.substring(0, dollar) : simple;
                String rest = dollar >= 0 ? simple.substring(dollar) : "";
                String tpath = "org/teavm/classlib/" + pkg + "T" + outer + rest;
                for (String path : new String[] { tpath, plain }) {
                    try {
                        java.util.Enumeration<java.net.URL> urls = loader.getResources(path);
                        while (urls.hasMoreElements()) {
                            try (java.io.InputStream in = urls.nextElement().openStream()) {
                                addBytes(out, seen, in.readAllBytes());
                            } catch (Exception e) {
                                // an unreadable copy is not evidence
                            }
                        }
                    } catch (Exception e) {
                        // classloader enumeration is best-effort here
                    }
                }
            }
            return out;
        });
    }

    private static void addBytes(java.util.List<byte[]> out, java.util.Set<String> seen, byte[] bytes) {
        String key = bytes.length + ":" + java.util.Arrays.hashCode(bytes);
        if (seen.add(key)) {
            out.add(bytes);
        }
    }

    // Referenced members per method of one class, from its bytecode.
    // Each reference: {kind, ownerInternal, name, descriptor}, kind in
    // {"m", "f", "t"}. The byte source is chosen by coverage: the
    // parse whose method set covers the model class's methods is the
    // class file the analyser parses.
    private static final java.util.Map<String, java.util.Map<String, java.util.List<String[]>>>
            REFS_CACHE = new java.util.concurrent.ConcurrentHashMap<>();

    private static java.util.Map<String, java.util.List<String[]>> refsOf(
            ReflectionContext context, String className) {
        return REFS_CACHE.computeIfAbsent(className, cn -> {
            // Candidate order (Lane G Final9, measured g40–g42):
            // classpath copies are authoritative WHEN ANY EXIST.
            // The union's classloader copies are evidence of last
            // resort, consulted only when the classpath has none
            // (java.time.temporal.WeekFields is that case — its
            // reference closure is what the union was built for).
            // Measured failure of the peer treatment: for
            // java.lang.reflect.Array the classlib TArray parse
            // failed the coverage test below, the union's JDK copy
            // was selected, and the JDK body's newInstance →
            // newArray (a JDK-private native, resolvable nowhere
            // in the model) pruned Arrays.copyOf and with it
            // ArrayList.ensureCapacity — the last falsifier arm.
            java.util.List<byte[]> candidates = classBytesAll(context, cn);
            if (candidates.isEmpty()) {
                candidates = classBytesUnion(context, cn);
            }
            if (candidates.isEmpty()) {
                return null;
            }
            java.util.Set<String> modelKeys = null;
            org.teavm.model.ClassReader model = context.getClassSource().get(cn);
            if (model != null) {
                modelKeys = new java.util.HashSet<>();
                for (org.teavm.model.MethodReader m : model.getMethods()) {
                    modelKeys.add(m.getDescriptor().toString());
                }
            }
            java.util.Map<String, java.util.List<String[]>> chosen = null;
            for (byte[] bytes : candidates) {
                java.util.Map<String, java.util.List<String[]>> map = parseRefs(bytes);
                if (chosen == null) {
                    chosen = map;
                }
                if (modelKeys == null || map.keySet().containsAll(modelKeys)) {
                    chosen = map;
                    break;
                }
            }
            return chosen;
        });
    }

    private static java.util.Map<String, java.util.List<String[]>> parseRefs(byte[] bytes) {
        java.util.Map<String, java.util.List<String[]>> map = new java.util.HashMap<>();
        org.objectweb.asm.ClassReader reader = new org.objectweb.asm.ClassReader(bytes);
        reader.accept(new ClassVisitor(Opcodes.ASM9) {
            @Override
            public MethodVisitor visitMethod(int access, String name, String desc,
                    String signature, String[] exceptions) {
                java.util.List<String[]> refs = new java.util.ArrayList<>();
                map.put(name + translateDesc(desc), refs);
                return new MethodVisitor(Opcodes.ASM9) {
                    @Override
                    public void visitMethodInsn(int opcode, String owner, String mname,
                            String mdesc, boolean isInterface) {
                        refs.add(new String[] { "m", owner, mname, translateDesc(mdesc) });
                    }

                    @Override
                    public void visitFieldInsn(int opcode, String owner, String fname,
                            String fdesc) {
                        refs.add(new String[] { "f", owner, fname, fdesc });
                    }

                    @Override
                    public void visitTypeInsn(int opcode, String type) {
                        if (!type.startsWith("[")) {
                            refs.add(new String[] { "t", type, "", "" });
                        }
                    }

                    @Override
                    public void visitTryCatchBlock(org.objectweb.asm.Label start,
                            org.objectweb.asm.Label end, org.objectweb.asm.Label handler,
                            String type) {
                        if (type != null && !type.startsWith("[")) {
                            refs.add(new String[] { "t", type, "", "" });
                        }
                    }
                };
            }
        }, org.objectweb.asm.ClassReader.SKIP_DEBUG | org.objectweb.asm.ClassReader.SKIP_FRAMES);
        return map;
    }

    // The model (JDK) name for a bytecode internal name: classlib
    // T-classes translate back to their JDK names; everything else is
    // the name itself, dotted.
    // A bytecode descriptor in model name space: classlib types
    // appear in raw descriptors under their T-names
    // (Lorg/teavm/classlib/java/util/TUUID;) and in model descriptors
    // under their JDK names (Ljava/util/UUID;). Keys and lookups must
    // share one space or self-referential signatures never match
    // (measured: UUID.nameUUIDFromBytes, whose return type is its own
    // class, was invisible to the filter for exactly this reason).
    private static String translateDesc(String desc) {
        if (!desc.contains("Lorg/teavm/classlib/") && !desc.contains("Limpl/")) {
            return desc;
        }
        StringBuilder out = new StringBuilder();
        int i = 0;
        while (i < desc.length()) {
            int at = desc.indexOf('L', i);
            if (at < 0) {
                out.append(desc, i, desc.length());
                break;
            }
            int semi = desc.indexOf(';', at);
            if (semi < 0) {
                out.append(desc, i, desc.length());
                break;
            }
            String internal = desc.substring(at + 1, semi);
            if (internal.startsWith("org/teavm/classlib/") || internal.startsWith("impl/")) {
                out.append(desc, i, at);
                out.append('L').append(modelName(internal).replace('.', '/')).append(';');
            } else {
                out.append(desc, i, semi + 1);
            }
            i = semi + 1;
        }
        return out.toString();
    }

    private static String modelName(String internal) {
        // Classlib-internal classes are referenced from classlib
        // bytecode by package-relative names (impl/unicode/... for
        // org.teavm.classlib.impl.unicode.*); expand to the full name.
        if (internal.startsWith("impl/")) {
            internal = "org/teavm/classlib/" + internal;
        }
        String name = internal.replace('/', '.');
        String prefix = "org.teavm.classlib.";
        if (name.startsWith(prefix)) {
            String rest = name.substring(prefix.length());
            int dot = rest.lastIndexOf('.');
            String pkg = dot >= 0 ? rest.substring(0, dot + 1) : "";
            String simple = dot >= 0 ? rest.substring(dot + 1) : rest;
            int dollar = simple.indexOf('$');
            String outer = dollar >= 0 ? simple.substring(0, dollar) : simple;
            String tail = dollar >= 0 ? simple.substring(dollar) : "";
            if (outer.startsWith("T") && outer.length() > 1) {
                outer = outer.substring(1);
            }
            return pkg + outer + tail;
        }
        return name;
    }

    private static org.teavm.model.ClassReader classOf(ReflectionContext context, String internal) {
        org.teavm.model.ClassReaderSource source = context.getClassSource();
        org.teavm.model.ClassReader cls = source.get(modelName(internal));
        if (cls == null) {
            cls = source.get(internal.replace('/', '.'));
        }
        return cls;
    }

    private static org.teavm.model.MethodReader findMethod(org.teavm.model.ClassReader cls,
            String key) {
        for (org.teavm.model.MethodReader m : cls.getMethods()) {
            if (m.getDescriptor().toString().equals(key)) {
                return m;
            }
        }
        return null;
    }

    private static class Resolved {
        org.teavm.model.MethodReader method;
        String ownerName;
    }

    private static Resolved resolveMethod(ReflectionContext context,
            String ownerInternal, String name, String desc) {
        org.teavm.model.ClassReader cls = classOf(context, ownerInternal);
        if (cls == null) {
            return null;
        }
        String key = name + desc;
        if (name.equals("<init>") || name.equals("<clinit>")) {
            org.teavm.model.MethodReader m = findMethod(cls, key);
            if (m == null) {
                return null;
            }
            Resolved r = new Resolved();
            r.method = m;
            r.ownerName = cls.getName();
            return r;
        }
        org.teavm.model.ClassReaderSource source = context.getClassSource();
        java.util.Deque<org.teavm.model.ClassReader> work = new java.util.ArrayDeque<>();
        java.util.Set<String> seen = new java.util.HashSet<>();
        work.add(cls);
        while (!work.isEmpty()) {
            org.teavm.model.ClassReader cur = work.removeFirst();
            if (cur == null || !seen.add(cur.getName())) {
                continue;
            }
            org.teavm.model.MethodReader m = findMethod(cur, key);
            if (m != null) {
                Resolved r = new Resolved();
                r.method = m;
                r.ownerName = cur.getName();
                return r;
            }
            if (cur.getParent() != null) {
                work.add(source.get(cur.getParent()));
            }
            for (String iface : cur.getInterfaces()) {
                work.add(source.get(iface));
            }
        }
        return null;
    }

    private static boolean resolveField(ReflectionContext context,
            String ownerInternal, String name) {
        org.teavm.model.ClassReader cls = classOf(context, ownerInternal);
        if (cls == null) {
            return false;
        }
        org.teavm.model.ClassReaderSource source = context.getClassSource();
        java.util.Deque<org.teavm.model.ClassReader> work = new java.util.ArrayDeque<>();
        java.util.Set<String> seen = new java.util.HashSet<>();
        work.add(cls);
        while (!work.isEmpty()) {
            org.teavm.model.ClassReader cur = work.removeFirst();
            if (cur == null || !seen.add(cur.getName())) {
                continue;
            }
            if (cur.getField(name) != null) {
                return true;
            }
            if (cur.getParent() != null) {
                work.add(source.get(cur.getParent()));
            }
            for (String iface : cur.getInterfaces()) {
                work.add(source.get(iface));
            }
        }
        return false;
    }

    private static final java.util.Map<String, Boolean> VERDICTS =
            new java.util.concurrent.ConcurrentHashMap<>();
    private static final java.util.Set<String> IN_PROGRESS =
            java.util.concurrent.ConcurrentHashMap.newKeySet();

    private static boolean linkable(ReflectionContext context, String className,
            org.teavm.model.MethodReader method) {
        return closureClean(context, className, method.getDescriptor().toString());
    }

    // True when the method's bytecode references, and the closures of
    // everything it references, resolve in this closed world.
    private static boolean closureClean(ReflectionContext context, String className,
            String methodKey) {
        String verdictKey = className + "#" + methodKey;
        Boolean memo = VERDICTS.get(verdictKey);
        if (memo != null) {
            return memo;
        }
        if (!IN_PROGRESS.add(verdictKey)) {
            return true;
        }
        boolean ok = true;
        try {
            java.util.Map<String, java.util.List<String[]>> byMethod = refsOf(context, className);
            java.util.List<String[]> refs = byMethod == null ? null : byMethod.get(methodKey);
            if (refs != null) {
                for (String[] ref : refs) {
                    if (!refClean(context, ref)) {
                        ok = false;
                        break;
                    }
                }
            }
        } finally {
            IN_PROGRESS.remove(verdictKey);
        }
        VERDICTS.put(verdictKey, ok);
        return ok;
    }

    // The phantom test, corrected (Lane G): a referenced class is
    // unlinkable only when it exists nowhere in the analyser's world.
    // Existence, in order: platform-internal classes (org.teavm.* —
    // the generator's own machinery, present by construction);
    // bytes in a build classpath entry under the T-path or the plain
    // path; java.time.* through its threeten substitution target;
    // a $-inner class through its outer class (inner classes are
    // compiled into their outer class's artifact; the analyser
    // synthesises the lambda forms). What remains is the true
    // phantom: a class the host JDK's fallback invented
    // (java.security.MessageDigest is the measured case).
    private static boolean bytesExist2(ReflectionContext context, String internal) {
        String in = internal;
        while (in.startsWith("[")) {
            in = in.substring(1);
        }
        if (in.length() > 1 && in.startsWith("L") && in.endsWith(";")) {
            in = in.substring(1, in.length() - 1);
        }
        // JS-backend variant classes cannot link on WasmGC: the
        // classlib's …JsImpl / …OverTypedArray / …OverDataView buffer
        // variants call @JSByRef typed-array factories the backend
        // rejects. Lane D's locus 2 excluded the same suffix family
        // from the by-name universe for exactly this reason (26
        // severe @JSByRef when rooted). Measured here (g34): the
        // @JSByRef callee check pruned the method-call retention of
        // ByteBufferJsImpl but CharBufferOverTypedArray survived via
        // a TYPE reference, which only this existence test sees —
        // so the variant family counts as non-existent for linking:
        // any closure that references one is unlinkable on this
        // target, which is the truth. ORDER MATTERS (measured g38):
        // references to these classes arrive in T-form
        // (org/teavm/classlib/java/nio/TCharBufferOverTypedArray —
        // TCharBuffer.wrap/allocate instantiate it directly), so
        // this check must run BEFORE the org/teavm existence pass
        // below or it never fires.
        {
            String model0 = modelName(in);
            int dot0 = model0.lastIndexOf('.');
            String simple0 = dot0 >= 0 ? model0.substring(dot0 + 1) : model0;
            int dollar0 = simple0.indexOf('$');
            if (dollar0 >= 0) {
                simple0 = simple0.substring(0, dollar0);
            }
            if (simple0.endsWith("JsImpl") || simple0.endsWith("OverTypedArray")
                    || simple0.endsWith("OverDataView")) {
                return false;
            }
        }
        if (in.startsWith("org/teavm/")) {
            return true;
        }
        if (!classBytesAll(context, modelName(in)).isEmpty()) {
            return true;
        }
        String model = modelName(in);
        if (model.startsWith("java.time.")) {
            return !classBytesAll(context, "org.threeten.bp." + model.substring("java.time.".length()))
                    .isEmpty();
        }
        int dollar = in.indexOf('$');
        if (dollar > 0) {
            return bytesExist2(context, in.substring(0, dollar));
        }
        return false;
    }

    private static boolean refClean(ReflectionContext context, String[] ref) {
        // Phantom rule: a referenced class that exists nowhere in
        // this world (see bytesExist2) cannot be emitted by the
        // backend, so any reference to it is unlinkable.
        if (!bytesExist2(context, ref[1])) {
            return false;
        }
        switch (ref[0]) {
            case "m": {
                Resolved callee = resolveMethod(context, ref[1], ref[2], ref[3]);
                if (callee == null || hasUnsupportedOn(callee.method)
                        || hasJSByRef(callee.method)) {
                    return false;
                }
                // Dispatch rule (Lane G, measured g36): a VIRTUAL call
                // on a java.nio buffer class retains, at the analyser,
                // every subclass implementation of the called method —
                // and every buffer class in this classlib has a
                // JS-backend variant implementation (…OverTypedArray /
                // …JsImpl) whose bodies call @JSByRef typed-array
                // factories the WasmGC backend rejects. The closure
                // judgement resolves the call to the declaring class
                // (CharBuffer.putImpl is abstract — no body, judged
                // clean), so it cannot see the dispatch targets; the
                // call itself is the unlinkable fact. Measured roots:
                // java.io.InputStreamReader.read, OutputStreamWriter
                // .write, PrintStream.print, Reader.read(CharBuffer)
                // — reflective wrappers for them retained
                // CharBufferOverTypedArray.getImpl/putImpl (severe 2).
                // Static buffer calls (wrap/allocate) do not dispatch
                // and are judged by their own bodies as before.
                if (!callee.method.hasModifier(org.teavm.model.ElementModifier.STATIC)
                        && callee.method.getLevel() != org.teavm.model.AccessLevel.PRIVATE
                        && isBufferClass(callee.ownerName)) {
                    return false;
                }
                return clinitClean(context, ref[1])
                        && closureClean(context, callee.ownerName, ref[2] + ref[3]);
            }
            case "f":
                return resolveField(context, ref[1], ref[2]) && clinitClean(context, ref[1]);
            case "t":
                return classOf(context, ref[1]) != null && clinitClean(context, ref[1]);
            default:
                return true;
        }
    }

    private static boolean isBufferClass(String modelName) {
        if (!modelName.startsWith("java.nio.")) {
            return false;
        }
        String simple = modelName.substring(modelName.lastIndexOf('.') + 1);
        int dollar = simple.indexOf('$');
        if (dollar >= 0) {
            simple = simple.substring(0, dollar);
        }
        return simple.endsWith("Buffer");
    }

    // A referenced class is initialised on first use; its <clinit> is
    // part of the retained closure and must be clean too.
    private static boolean clinitClean(ReflectionContext context, String ownerInternal) {
        org.teavm.model.ClassReader cls = classOf(context, ownerInternal);
        if (cls == null) {
            return false;
        }
        if (findMethod(cls, "<clinit>()V") == null) {
            return true;
        }
        return closureClean(context, cls.getName(), "<clinit>()V");
    }
}
