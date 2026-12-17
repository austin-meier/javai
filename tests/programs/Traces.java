import java.io.*;

public class Traces {
    static class Quiet extends RuntimeException {
        Quiet() {
            super("quiet", null, false, false);
        }
    }

    static void inner() {
        throw new IllegalStateException("inner");
    }

    static void outer() {
        try {
            inner();
        } catch (IllegalStateException e) {
            throw new RuntimeException("outer", e);
        }
    }

    public static void main(String[] args) {
        try {
            outer();
        } catch (RuntimeException e) {
            StringWriter text = new StringWriter();
            e.printStackTrace(new PrintWriter(text));
            System.out.print(text);
            StackTraceElement top = e.getStackTrace()[0];
            System.out.println(top.getClassName() + " " + top.getMethodName() + " " + top.getFileName() + " " + top.getLineNumber() + " " + e.getStackTrace().length);
        }
        Exception withSuppressed = new Exception("main");
        withSuppressed.addSuppressed(new IOException("closing"));
        withSuppressed.printStackTrace(System.out);
        Quiet quiet = new Quiet();
        quiet.addSuppressed(new RuntimeException());
        System.out.println(quiet.getStackTrace().length + " " + quiet.getSuppressed().length);
        StringBuffer buffer = new StringBuffer("ab").append(1).append('c').reverse();
        System.out.println(buffer + " " + buffer.length());
    }
}
