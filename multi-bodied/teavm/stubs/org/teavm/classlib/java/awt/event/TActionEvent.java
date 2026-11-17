package org.teavm.classlib.java.awt.event;

/** Stub java.awt.event.ActionEvent (see TFrame for the measured gap). */
public class TActionEvent {
    public static final int ACTION_PERFORMED = 1001;

    private final Object source;
    private final String command;

    public TActionEvent(Object source, int id, String command) {
        this.source = source;
        this.command = command;
    }

    public Object getSource() {
        return source;
    }

    public String getActionCommand() {
        return command;
    }
}
