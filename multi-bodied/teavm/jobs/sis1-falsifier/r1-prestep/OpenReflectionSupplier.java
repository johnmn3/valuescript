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
// R1 PRE-STEP WIDENING (2026-11-13, operator disposition after the SIS-1
// falsifier FAIL; measured, census-gated — the numbers below are this
// programme's, from the diagnostic counting-supplier pass and the widened
// build's REFLECT-CENSUS lines):
//   - The old measured-middle scope (java.lang.* + a hardcoded
//     clojure.lang data set) left every other class with EMPTY member
//     metadata: the falsifier measured java.util.ArrayList at
//     declared=0/ctors=0 in-image while its method bodies executed fine
//     under direct calls, so a sister seat could not serve an arbitrary
//     java library reflectively. That scope is gone.
//   - The literal full scope (every class) was measured too, and it is
//     NOT affordable: the diagnostic pass counted 5,809 classes flowing
//     into reflection queries (33,063 would-be methods), and the full
//     build died in dependency analysis with OutOfMemoryError: GC
//     overhead limit exceeded at a 10g heap on a quiet box (and at 6g
//     shared) — the C0 wall at programme scale.
//   - The widened scope below is everything EXCEPT the categories
//     that are pure cost with no reflection value, priced by the same
//     diagnostic pass:
//       * org.teavm.* platform internals (71 classes / 184 methods):
//         the runtime's own machinery, never user surface.
//       * compiler-generated function/anonymous/lambda classes (2,035
//         classes / 7,393 methods): Clojure AOT fn classes and lambda
//         impls are direct-linked in this pipeline by construction;
//         nobody's interop reflects on them (the pre-widening policy
//         excluded them on this ground, and the measurement stands).
    //     What remains — the JDK surface, clojure.lang, library and
    //     programme classes, data inner classes — is the sister's serving
    //     surface, and the build's REFLECT-CENSUS lines enumerate exactly
    //     what it covered. If a future programme OOMs the analyser even
    //     here, the census from the last good build names the set that
    //     has to narrow, and the narrowing is a policy change in
    //     reflectable() below, not a silent truncation.
    //   - RUNG 3 (2026-11-13): the rung-2 scope (which kept the Clojure
    //     namespace classes) died in dependency analysis at a 10g heap
    //     too — old gen pinned at 100%, full GCs back-to-back, the VM
    //     unresponsive to attach; killed at ~28 min. The diagnostic
    //     pass priced the namespace classes at 1,612 classes / 8,261
    //     methods / 1,577 ctors. They are invoked through the Var
    //     machinery, not reflection, so they come out; clojure.lang.*
    //     — the runtime data classes a sister's interop reflects on —
    //     stays. Expected covered volume after rung 3: ~2,091 classes /
    //     ~17,225 methods; the REFLECT-CENSUS remains the authority.
public class OpenReflectionSupplier implements ReflectionSupplier {
    private static boolean reflectable(String className) {
        // Synthetic $$_impl classes (annotation implementations) are not
        // reflection surface: making Retention$$_impl reflectable produced
        // a wasm module Node rejects (type error in its generated info
        // getter) — a backend codegen bug on synthetic classes.
        if (className.contains("$$")) {
            return false;
        }
        // Platform internals (see the widening note above).
        if (className.startsWith("org.teavm.")) {
            return false;
        }
        // Clojure namespace classes (rung 3, see the widening note
        // above): invoked through the Var machinery, not reflection.
        // clojure.lang.* stays reflectable.
        if (className.startsWith("clojure.")
                && !className.startsWith("clojure.lang.")) {
            return false;
        }
        // Compiler-generated function/anonymous/lambda classes.
        if (compilerGenerated(className)) {
            return false;
        }
        return true;
    }

    // Clojure AOT function classes (clojure.core$map$fn__5927,
    // app$handler$fn__123, anonymous $1/$2) and lambda impls
    // (…$lambda$_1_0): the segment after the last '$' carries the
    // generated shape — an fn/const__ prefix, a munged __<digits>
    // suffix, or a bare number. Data inner classes (PersistentVector$Node,
    // ArrayList$SubList, Map$Entry) have capitalised descriptive
    // segments and stay reflectable.
    private static boolean compilerGenerated(String className) {
        if (className.contains("$lambda$")) {
            return true;
        }
        int dollar = className.lastIndexOf('$');
        if (dollar < 0) {
            return false;
        }
        String tail = className.substring(dollar + 1);
        if (tail.startsWith("fn") || tail.startsWith("const__")) {
            return true;
        }
        if (!tail.isEmpty() && tail.chars().allMatch(Character::isDigit)) {
            return true;
        }
        return tail.matches(".*__[0-9]+.*");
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
        if (!reflectable(className)) {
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
        boolean[] found = { false };
        org.teavm.model.instructions.AbstractInstructionReader reader =
                new org.teavm.model.instructions.AbstractInstructionReader() {
                    @Override
                    public void invoke(org.teavm.model.VariableReader receiver,
                            org.teavm.model.VariableReader instance,
                            org.teavm.model.MethodReference ref,
                            java.util.List<? extends org.teavm.model.VariableReader> parameters,
                            org.teavm.model.instructions.InvocationType type) {
                        if (ref.getClassName().startsWith("org.teavm.")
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
}
