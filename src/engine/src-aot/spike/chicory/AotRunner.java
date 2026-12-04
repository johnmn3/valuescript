package spike.chicory;

// The runner over an AOT-compiled guest: Endive's build-time compiler turns
// the module into JVM bytecode (spike.aot.VsProgram*), which the sister's
// TeaVM build then compiles like any other Java (STATUS.md, speed). The
// module's metadata (its .meta: the module with code bodies stubbed) is a
// class-path resource as every module is (SPEC D5); execution is the
// compiled machine, not the interpreter.
//   AotRunner [<meta resource>]   default spike/aot/VsProgram.meta
public final class AotRunner {
    public static void main(String[] args) throws java.io.IOException {
        boolean fast = args.length > 0 && args[0].equals("--fast"); // the image entry's parse (AotRunnerTeaVM)
        if (fast) { // as AotRunnerTeaVM: no digest; with the endive patch, the .meta's stub bodies skipped
            System.setProperty("run.endive.wasm.Parser.DIGEST_ALGORITHM", "none");
            System.setProperty("run.endive.wasm.Parser.SKIP_CODE_BODIES", "true");
        }
        String meta = args.length > (fast ? 1 : 0) ? args[fast ? 1 : 0] : "spike/aot/VsProgram.meta";
        Runner.runModule(meta, spike.aot.VsProgram::create, null, fast);
    }
}
