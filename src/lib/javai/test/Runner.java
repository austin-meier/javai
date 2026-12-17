package javai.test;

import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.function.Executable;

public final class Runner {
    private static final int MOST_FRAMES = 6;

    private final List<String> problems = new ArrayList<>();
    private final long started = System.nanoTime();
    private String group = "";
    private int ran;
    private int skipped;
    private int failed;
    private int groupRan;
    private int groupSkipped;
    private int groupFailed;

    public void open(String name) {
        group = name;
        groupRan = 0;
        groupSkipped = 0;
        groupFailed = 0;
    }

    public boolean prepare(String location, Executable setup) {
        try {
            setup.execute();
            return true;
        } catch (Throwable problem) {
            note("", location, problem);
            return false;
        }
    }

    public void test(String name, String location, Executable body) {
        ran++;
        groupRan++;
        try {
            body.execute();
        } catch (Throwable problem) {
            note(" " + name, location, problem);
        }
    }

    public void skip(String name, String reason) {
        skipped++;
        groupSkipped++;
    }

    public void close() {
        if (groupRan + groupSkipped + groupFailed == 0) return;
        StringBuilder line = new StringBuilder(groupFailed == 0 ? "ok   " : "FAIL ");
        line.append(group).append("  ").append(count(groupRan, "test"));
        if (groupFailed > 0) line.append(", ").append(groupFailed).append(" failed");
        if (groupSkipped > 0) line.append(", ").append(groupSkipped).append(" skipped");
        System.out.println(line);
    }

    public void finish() {
        for (String problem : problems) System.out.println("\n" + problem);
        long millis = (System.nanoTime() - started) / 1000000;
        String summary = count(ran, "test") + (failed > 0 ? ", " + failed + " failed" : "") + (skipped > 0 ? ", " + skipped + " skipped" : "");
        System.out.println("\n" + summary + ", " + millis + " ms");
        if (failed > 0) throw new TestsFailed();
    }

    public static String row(Object[] values) {
        StringBuilder text = new StringBuilder();
        for (Object value : values) text.append(text.isEmpty() ? "" : ", ").append(Diff.show(value));
        return text.toString();
    }

    private static String count(int number, String noun) {
        return number + " " + noun + (number == 1 ? "" : "s");
    }

    private void note(String name, String location, Throwable problem) {
        failed++;
        groupFailed++;
        StringBuilder text = new StringBuilder(group).append(name);
        boolean asserted = problem instanceof AssertionError;
        String message = asserted ? problem.getMessage() : problem.toString();
        text.append("\n    ").append((message == null ? problem.toString() : message).replace("\n", "\n    "));
        String[] frames = framesOf(problem);
        int shown = Math.min(frames.length, asserted ? 1 : MOST_FRAMES);
        for (int i = 0; i < shown; i++) text.append("\n    at ").append(frames[i]);
        if (shown == 0) text.append("\n    at ").append(location);
        problems.add(text.toString());
    }

    private static native String[] framesOf(Throwable problem);
}
