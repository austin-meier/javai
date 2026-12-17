package java.lang;

public class Throwable {
    private String message;
    private Throwable cause;
    private int[] backtrace;
    private Throwable[] suppressed = new Throwable[0];
    private boolean suppressing = true;
    private StackTraceElement[] stackTrace;

    public Throwable() {
        fillInStackTrace();
    }

    public Throwable(String message) {
        this.message = message;
        fillInStackTrace();
    }

    public Throwable(String message, Throwable cause) {
        this.message = message;
        this.cause = cause;
        fillInStackTrace();
    }

    public Throwable(Throwable cause) {
        this.message = cause == null ? null : cause.toString();
        this.cause = cause;
        fillInStackTrace();
    }

    protected Throwable(String message, Throwable cause, boolean enableSuppression, boolean writableStackTrace) {
        this.message = message;
        this.cause = cause;
        this.suppressing = enableSuppression;
        if (writableStackTrace) fillInStackTrace();
        else stackTrace = new StackTraceElement[0];
    }

    public native Throwable fillInStackTrace();

    public String getMessage() {
        return message;
    }

    public String getLocalizedMessage() {
        return getMessage();
    }

    public Throwable getCause() {
        return cause;
    }

    public Throwable initCause(Throwable cause) {
        this.cause = cause;
        return this;
    }

    public final void addSuppressed(Throwable exception) {
        if (exception == this) throw new IllegalArgumentException("Self-suppression not permitted", exception);
        if (exception == null) throw new NullPointerException("Cannot suppress a null exception.");
        if (!suppressing) return;
        Throwable[] grown = new Throwable[suppressed.length + 1];
        for (int i = 0; i < suppressed.length; i++) grown[i] = suppressed[i];
        grown[suppressed.length] = exception;
        suppressed = grown;
    }

    public final Throwable[] getSuppressed() {
        Throwable[] copy = new Throwable[suppressed.length];
        for (int i = 0; i < suppressed.length; i++) copy[i] = suppressed[i];
        return copy;
    }

    public StackTraceElement[] getStackTrace() {
        StackTraceElement[] trace = ourStackTrace();
        StackTraceElement[] copy = new StackTraceElement[trace.length];
        for (int i = 0; i < trace.length; i++) copy[i] = trace[i];
        return copy;
    }

    public void setStackTrace(StackTraceElement[] stackTrace) {
        StackTraceElement[] copy = new StackTraceElement[stackTrace.length];
        for (int i = 0; i < stackTrace.length; i++) {
            if (stackTrace[i] == null) throw new NullPointerException("stackTrace[" + i + "]");
            copy[i] = stackTrace[i];
        }
        this.stackTrace = copy;
    }

    private StackTraceElement[] ourStackTrace() {
        if (stackTrace == null) {
            String[] names = JavaiRuntime.frameNames(this);
            int[] lines = JavaiRuntime.frameLines(this);
            StackTraceElement[] trace = new StackTraceElement[lines.length];
            for (int i = 0; i < lines.length; i++) trace[i] = new StackTraceElement(names[i * 3], names[i * 3 + 1], names[i * 3 + 2], lines[i]);
            stackTrace = trace;
        }
        return stackTrace;
    }

    public void printStackTrace() {
        printStackTrace(System.err);
    }

    public void printStackTrace(java.io.PrintStream stream) {
        stream.print(traceText());
    }

    public void printStackTrace(java.io.PrintWriter writer) {
        writer.print(traceText());
    }

    String traceText() {
        Seen seen = new Seen();
        seen.add(this);
        StackTraceElement[] trace = ourStackTrace();
        String text = toString() + "\n";
        for (StackTraceElement element : trace) text += "\tat " + element.toString() + "\n";
        for (Throwable each : suppressed) text += each.enclosedTrace(trace, "Suppressed: ", "\t", seen);
        Throwable ourCause = getCause();
        return ourCause == null ? text : text + ourCause.enclosedTrace(trace, "Caused by: ", "", seen);
    }

    private String enclosedTrace(StackTraceElement[] enclosing, String caption, String prefix, Seen seen) {
        if (seen.contains(this)) return prefix + caption + "[CIRCULAR REFERENCE: " + toString() + "]\n";
        seen.add(this);
        StackTraceElement[] trace = ourStackTrace();
        int m = trace.length - 1;
        int n = enclosing.length - 1;
        while (m >= 0 && n >= 0 && trace[m].equals(enclosing[n])) {
            m--;
            n--;
        }
        int inCommon = trace.length - 1 - m;
        String text = prefix + caption + toString() + "\n";
        for (int i = 0; i <= m; i++) text += prefix + "\tat " + trace[i].toString() + "\n";
        if (inCommon != 0) text += prefix + "\t... " + inCommon + " more\n";
        for (Throwable each : suppressed) text += each.enclosedTrace(trace, "Suppressed: ", prefix + "\t", seen);
        Throwable ourCause = getCause();
        return ourCause == null ? text : text + ourCause.enclosedTrace(trace, "Caused by: ", prefix, seen);
    }

    public String toString() {
        String detail = getLocalizedMessage();
        String name = getClass().getName();
        return detail != null ? name + ": " + detail : name;
    }

    private static final class Seen {
        private Throwable[] items = new Throwable[4];
        private int count;

        boolean contains(Throwable thrown) {
            for (int i = 0; i < count; i++) {
                if (items[i] == thrown) return true;
            }
            return false;
        }

        void add(Throwable thrown) {
            if (count == items.length) {
                Throwable[] grown = new Throwable[count * 2];
                for (int i = 0; i < count; i++) grown[i] = items[i];
                items = grown;
            }
            items[count++] = thrown;
        }
    }
}
