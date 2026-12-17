import java.io.*;
import java.util.*;

public class Resources {
    static final List<String> LOG = new ArrayList<>();

    record Res(String name, boolean failClose) implements AutoCloseable {
        Res {
            LOG.add("open " + name);
        }

        public void close() {
            LOG.add("close " + name);
            if (failClose) throw new IllegalStateException("close " + name);
        }
    }

    static String run(boolean failBody, boolean failA, boolean failB) {
        LOG.clear();
        try (Res a = new Res("a", failA); var b = new Res("b", failB)) {
            LOG.add("body " + a.name() + b.name());
            if (failBody) throw new IllegalArgumentException("body");
        } catch (RuntimeException e) {
            LOG.add("caught " + e.getMessage() + " suppressed " + Arrays.toString(e.getSuppressed()));
        } finally {
            LOG.add("finally");
        }
        return String.join(", ", LOG);
    }

    static int early() {
        Res shared = new Res("shared", false);
        try (shared; Res other = null) {
            return 1;
        }
    }

    public static void main(String[] args) {
        for (boolean[] c : new boolean[][] { { false, false, false }, { true, false, false }, { true, true, true }, { false, false, true } }) System.out.println(run(c[0], c[1], c[2]));
        LOG.clear();
        System.out.println(early() + " " + LOG);
    }
}
