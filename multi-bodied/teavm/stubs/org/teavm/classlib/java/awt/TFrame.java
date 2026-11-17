package org.teavm.classlib.java.awt;

/**
 * Stub: TeaVM 0.14.1's classlib has java.awt.Color/Dimension/Point only —
 * no Frame (measured 2026-11-10, c0-conformance chunk-04 build: "Class
 * java.awt.Frame was not found", via clojure.inspector's GUI tree).
 * There is no windowing system in the Wasm GC body; construction throws.
 */
public class TFrame {
    public TFrame() {
        throw new UnsupportedOperationException("java.awt.Frame: no AWT in spike classlib");
    }

    public TFrame(String title) {
        throw new UnsupportedOperationException("java.awt.Frame: no AWT in spike classlib");
    }
}
