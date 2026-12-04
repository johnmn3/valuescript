package ejt;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.Properties;
import org.teavm.backend.wasm.WasmGCTarget;
import org.teavm.cache.AlwaysStaleCacheStatus;
import org.teavm.cache.EmptyProgramCache;
import org.teavm.classlib.impl.JCLPlugin;
import org.teavm.dependency.PreciseDependencyAnalyzer;
import org.teavm.diagnostics.Problem;
import org.teavm.jso.impl.JSOPlugin;
import org.teavm.model.PreOptimizingClassHolderSource;
import org.teavm.model.ReferenceCache;
import org.teavm.parsing.ClasspathClassHolderSource;
import org.teavm.parsing.resource.ResourceProvider;
import org.teavm.platform.plugin.PlatformPlugin;
import org.teavm.vm.DirectoryBuildTarget;
import org.teavm.vm.TeaVM;
import org.teavm.vm.TeaVMBuilder;
import org.teavm.vm.TeaVMOptimizationLevel;

/**
 * Track B proof: TeaVM's own compiler pipeline (class parsing, dependency analysis, SSA optimizer, WasmGC backend)
 * as a program. Built for the JVM it is a reference run; built by TeaVM's C backend and wasi-sdk it runs inside
 * wasmtime and compiles the same guest class to the same WasmGC module.
 *
 *   TeaVMInWasm <classpath-dir> <guest main class> <out-dir> [reps]
 *
 * <classpath-dir> holds one directory per class-path entry (TeaVM's jars unpacked, META-INF/teavm.properties included, and the guest's classes) (a WASI preopen when
 * this runs in wasmtime). Plugins are installed by name, in TeaVMPluginReader's order (Platform, then JCL and JSO,
 * both @After(PlatformPlugin)): no ServiceLoader, no Class.forName. The metaprogramming plugin is not installed: it
 * runs compile-time code through a JVM class loader, and nothing this guest reaches uses it.
 */
public final class TeaVMInWasm {
    static boolean progress;
    // Track B memory baseline: high-water of the managed heap (on a TeaVM C image Runtime.totalMemory() is the GC heap
    // size, GC.availableBytes()), sampled at every phase and progress tick of the compile
    static long heapPeak;

    static void sampleHeap() {
        long total = Runtime.getRuntime().totalMemory();
        if (total > heapPeak) {
            heapPeak = total;
        }
    }

    private TeaVMInWasm() {
    }

    public static void main(String[] args) throws Exception {
        File root = new File(args[0]);
        String mainClass = args[1];
        File out = new File(args[2]);
        int reps = args.length > 3 ? Integer.parseInt(args[3]) : 1;
        // a fifth argument "progress": phases on stderr (a TeaVM C image has no system properties and no getenv)
        progress = args.length > 4 && "progress".equals(args[4]);
        out.mkdirs();
        CompileTimeClassTable.install();
        for (int rep = 1; rep <= reps; rep++) {
            long t0 = System.nanoTime();
            int problems = compileReporting(root, mainClass, out);
            long ms = (System.nanoTime() - t0) / 1_000_000;
            File wasm = new File(out, "fib.wasm");
            sampleHeap();
            say("TeaVMInWasm rep=" + rep + " ms=" + ms + " problems=" + problems + " out=" + wasm.length() + "B"
                    + " heapPeak=" + heapPeak + "B");
        }
    }

    // the exception chain, class then message: a TeaVM C image's uncaught-exception report prints
    // only the frames
    // one line on stdout, flushed: a TeaVM C image buffers stdout and loses the buffer if it aborts
    static void say(String line) {
        System.out.println(line);
        System.out.flush();
    }

    static void step(String what) {
        if (progress) {
            say("TeaVMInWasm step: " + what);
        }
    }

    static int compileReporting(File root, String mainClass, File out) {
        try {
            return compile(root, mainClass, out);
        } catch (Throwable t) {
            for (Throwable c = t; c != null; c = c.getCause()) {
                say("TeaVMInWasm FAILED: " + c.getClass().getName());
                say("TeaVMInWasm message: " + c.getMessage());
                c.printStackTrace();
            }
            return -1;
        }
    }

    static int compile(File root, String mainClass, File out) {
        ReferenceCache cache = new ReferenceCache();
        List<File> cp = new ArrayList<>();
        String[] names = root.list();
        java.util.Arrays.sort(names);
        for (String name : names) {
            File entry = new File(root, name);
            if (entry.isDirectory()) {
                cp.add(entry);
            }
        }
        if (progress) {
            say("TeaVMInWasm class path: " + cp.size() + " entries");
        }
        try (ResourceProvider rp = ResourceProvider.ofClassPath(cp)) {
            step("resource provider open");
            WasmGCTarget target = new WasmGCTarget();
            target.setObfuscated(false);
            target.setStrict(true);
            TeaVM vm = new TeaVMBuilder(target)
                    .setReferenceCache(cache)
                    .setClassLoader(new DirClassLoader(cp))
                    .setClassSource(new PreOptimizingClassHolderSource(new ClasspathClassHolderSource(rp, cache)))
                    .setResourceProvider(rp)
                    .setDependencyAnalyzerFactory(PreciseDependencyAnalyzer::new)
                    .setObfuscated(false)
                    .setStrict(true)
                    .build();
            step("TeaVM built");
            vm.setProperties(new Properties());
            vm.setProgramCache(EmptyProgramCache.INSTANCE);
            vm.setCacheStatus(AlwaysStaleCacheStatus.INSTANCE);
            vm.setOptimizationLevel(TeaVMOptimizationLevel.ADVANCED);
            {
                vm.setProgressListener(new org.teavm.vm.TeaVMProgressListener() {
                    @Override
                    public org.teavm.vm.TeaVMProgressFeedback phaseStarted(org.teavm.vm.TeaVMPhase phase, int count) {
                        sampleHeap();
                        if (progress) {
                            say("TeaVMInWasm phase " + phase + " count=" + count);
                        }
                        return org.teavm.vm.TeaVMProgressFeedback.CONTINUE;
                    }

                    @Override
                    public org.teavm.vm.TeaVMProgressFeedback progressReached(int progress) {
                        sampleHeap();
                        return org.teavm.vm.TeaVMProgressFeedback.CONTINUE;
                    }
                });
            }
            new PlatformPlugin().install(vm);
            step("PlatformPlugin installed");
            new JCLPlugin().install(vm);
            step("JCLPlugin installed");
            new JSOPlugin().install(vm);
            step("JSOPlugin installed");
            vm.setEntryPoint(mainClass);
            vm.setEntryPointName("main");
            vm.build(new DirectoryBuildTarget(out), "fib.wasm");
            step("build returned");
            List<Problem> severe = vm.getProblemProvider().getSevereProblems();
            for (Problem p : severe) {
                System.out.println("TeaVMInWasm problem: " + p.getText() + " " + java.util.Arrays.toString(p.getParams()));
            }
            return vm.getProblemProvider().getProblems().size();
        }
    }
}
