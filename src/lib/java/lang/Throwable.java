package java.lang;

public class Throwable {
    private String message;
    private Throwable cause;
    private int[] backtrace;
    private Throwable[] suppressed = new Throwable[0];

    public Throwable() {}

    public Throwable(String message) {
        this.message = message;
    }

    public Throwable(String message, Throwable cause) {
        this.message = message;
        this.cause = cause;
    }

    public Throwable(Throwable cause) {
        this.message = cause == null ? null : cause.toString();
        this.cause = cause;
    }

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

    public String toString() {
        String detail = getLocalizedMessage();
        String name = getClass().getName();
        return detail != null ? name + ": " + detail : name;
    }
}
