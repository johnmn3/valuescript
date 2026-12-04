package spike.chicory;

import java.io.IOException;

// The launcher's entry for a native (TeaVM C backend) AOT build (STATUS.md, native runner): the program's
// arguments are the guest's WASI argv. vs-aot passes the module's path, as the user wrote it, first, so argv[0] is
// what wasmtime gives (run directly with no arguments, argv is just "program"). The guest's stdout and stderr
// stream to the process's, and the process exits with the guest's exit code. The image holds one program: Endive's
// build-time compiler output for it (spike.aot.VsProgram) and its .meta resource.
public final class AotMain {
    public static void main(String[] args) throws IOException {
        System.setProperty("run.endive.wasm.Parser.DIGEST_ALGORITHM", "none"); // before Parser's <clinit>
        System.setProperty("run.endive.wasm.Parser.SKIP_CODE_BODIES", "true"); // the endive patch: stub bodies
        String[] argv = args.length > 0 ? args : new String[] {"program"};
        int code = Runner.runStreaming(
                "spike/aot/VsProgram.meta",
                spike.aot.VsProgram::create,
                LinearMemory::new,
                argv,
                System.out,
                System.err);
        System.out.flush();
        System.err.flush();
        if (code != 0) {
            Runtime.getRuntime().exit(code); // the classlib patch: C's exit on the C backend
        }
    }
}
