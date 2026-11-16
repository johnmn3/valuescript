package spike;

import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.List;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

// C10 discriminator 1 (campaign/c10.md §5.1): ZERO live Eve pins at any park
// point. Tier-1 static arm, run by the build (JOB-C10-M23) over the AOT
// class dirs: within any single method, a call that ACQUIRES an Eve epoch
// pin (eve.atom's pin-epoch! / mmap-pin-epoch!, however the AOT compiler
// names the fn class) that is not matched by an unpin call BEFORE a park
// point in the same method's instruction order is a build error.
//
// Park points (direct calls only): Thread.sleep, Thread.switchContext,
// Object.wait / waitImpl / monitorEnterWait,
// ArrayBlockingQueue.waitForChange, and the MONITORENTER instruction.
// The scan is a linear instruction-order approximation: it is conservative
// across branches (an unpin on a later linear position counts as closing
// the pin even if some path skips it is NOT detected; a park on a path
// where the pin was never taken can false-positive if a pin call precedes
// it linearly in another branch). Hits are printed as PIN-CHECK lines and
// the process exits 3; the job log is the evidence a human re-derives from.
//
// NOT covered, by construction (named in c10.md §H2.4): a pin held by a
// CALLER while a dynamically-dispatched fn (a swap! f, a read-region body)
// parks — that is Eve's own lexical pin scope ("pins stay lexical inside
// one swap", §5.1), a dynamic extent, not a park point inside the
// pin-holding method. eve.read-region/hold! acquires through a fn value,
// also invisible here; its acquire fn is pin-epoch! itself, whose own body
// is scanned (it parks on its pin-lock monitor only BEFORE the pin call,
// in instruction order — no hit).
public class PinCheck {
  // AOT + direct linking (build.sh sets clojure.compiler.direct-linking):
  // a call to eve.atom's pin-epoch! is an invoke on the fn class
  // eve/atom$pin_epoch_BANG_ (method invoke/invokeStatic). The identity is
  // in the OWNER, not the method name.
  static boolean isPin(String owner, String name) {
    return owner.equals("eve/atom$pin_epoch_BANG_")
        || owner.equals("eve/atom$mmap_pin_epoch_BANG_");
  }
  static boolean isUnpin(String owner, String name) {
    return owner.equals("eve/atom$unpin_epoch_BANG_")
        || owner.equals("eve/atom$mmap_unpin_epoch_BANG_");
  }
  static boolean isPark(String owner, String name) {
    if (owner.equals("java/lang/Thread"))
      return name.equals("sleep") || name.equals("switchContext");
    if (owner.equals("java/lang/Object"))
      return name.equals("wait") || name.equals("waitImpl") || name.equals("monitorEnterWait");
    if (owner.equals("java/util/concurrent/ArrayBlockingQueue"))
      return name.equals("waitForChange");
    return false;
  }

  static class MethodScan extends MethodVisitor {
    final String where;
    int pins = 0;
    MethodScan(String where) { super(Opcodes.ASM9); this.where = where; }
    @Override public void visitMethodInsn(int op, String owner, String name, String desc, boolean itf) {
      if (isPin(owner, name)) {
        pins++;
      } else if (isUnpin(owner, name)) {
        if (pins > 0) pins--;
      } else if (pins > 0 && isPark(owner, name)) {
        hits.add(where + " park " + owner + "." + name + " with " + pins + " live pin(s)");
      }
    }
    @Override public void visitInsn(int op) {
      if (op == Opcodes.MONITORENTER && pins > 0) {
        hits.add(where + " park MONITORENTER with " + pins + " live pin(s)");
      }
    }
  }

  static final List<String> hits = new ArrayList<>();
  static int methods = 0, pinning = 0;

  public static void main(String[] args) throws Exception {
    List<File> classes = new ArrayList<>();
    for (String a : args) collect(new File(a), classes);
    for (File f : classes) {
      try (InputStream in = new FileInputStream(f)) {
        ClassReader cr = new ClassReader(in);
        String cname = cr.getClassName();
        cr.accept(new ClassVisitor(Opcodes.ASM9) {
          @Override public MethodVisitor visitMethod(int acc, String name, String desc,
                                                       String sig, String[] ex) {
            methods++;
            return new MethodScan(cname + "." + name + desc) {
              @Override public void visitEnd() { if (pins > 0) pinning++; super.visitEnd(); }
            };
          }
        }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
      }
    }
    System.out.println("PIN-CHECK scanned methods " + methods + " pin-open-at-exit " + pinning
        + " hits " + hits.size());
    for (String h : hits) System.out.println("PIN-CHECK HIT " + h);
    if (!hits.isEmpty()) System.exit(3);
  }

  static void collect(File f, List<File> out) {
    if (f.isDirectory()) {
      File[] kids = f.listFiles();
      if (kids != null) for (File k : kids) collect(k, out);
    } else if (f.getName().endsWith(".class")) out.add(f);
  }
}
