package probe;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;

/** teavm_library mechanics probe (NOT the §4.2 fixture): the fixture's surface minus Files.readString,
 *  which the TeaVM 0.14.1-c1 classlib cannot compile (TReader has no transferTo(Writer)). */
public final class TimeProbe {
  private TimeProbe() {}

  public static String stamp(Path path) throws Exception {
    Files.writeString(path, Instant.now().toString());
    return new String(Files.readAllBytes(path), StandardCharsets.UTF_8);
  }
}
