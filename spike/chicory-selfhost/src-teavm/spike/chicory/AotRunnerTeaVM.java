package spike.chicory;

// The image's entry over an AOT-compiled guest (STATUS.md, speed): Endive's compiled machine, the guest's memory
// in the runner's own linear memory (LinearMemory), and the .meta parsed without digest or validation (Endive's
// build-time compiler validated the module when it compiled it).
public final class AotRunnerTeaVM {
    public static void main(String[] args) throws java.io.IOException {
        System.setProperty("run.endive.wasm.Parser.DIGEST_ALGORITHM", "none"); // before Parser's <clinit>
        System.setProperty("run.endive.wasm.Parser.SKIP_CODE_BODIES", "true"); // the endive patch: stub bodies
        Runner.runModule(
                args.length > 0 ? args[0] : "spike/aot/VsProgram.meta",
                spike.aot.VsProgram::create,
                LinearMemory::new,
                true);
    }
}
