package probe;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;

/** teavm_library mechanics probe (NOT the §4.2 fixture): the fixture's surface with Files.readAllBytes for
 *  Files.readString (written before the fork's TReader.transferTo fix, 0068983c; kept as a second module). */
public final class TimeProbe {
  private TimeProbe() {}

  public static String stamp(Path path) throws Exception {
    Files.writeString(path, Instant.now().toString());
    return new String(Files.readAllBytes(path), StandardCharsets.UTF_8);
  }
}
