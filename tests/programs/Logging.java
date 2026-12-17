import java.util.ArrayList;
import java.util.List;
import java.util.logging.*;

public class Logging {
    static final List<String> SEEN = new ArrayList<>();

    static class Collect extends Handler {
        @Override
        public void publish(LogRecord record) {
            if (!isLoggable(record)) return;
            SEEN.add(record.getLoggerName() + " " + record.getLevel() + " " + getFormatter().formatMessage(record) + " @" + record.getSourceClassName() + "." + record.getSourceMethodName() + (record.getThrown() == null ? "" : " !" + record.getThrown().getMessage()));
        }

        @Override
        public void flush() {}

        @Override
        public void close() {}
    }

    static class Stripped extends Formatter {
        private final SimpleFormatter simple = new SimpleFormatter();

        @Override
        public String format(LogRecord record) {
            String text = simple.format(record);
            return "[" + text.substring(text.indexOf("M ") + 2);
        }

        @Override
        public String getHead(Handler handler) {
            return "<head>\n";
        }

        @Override
        public String getTail(Handler handler) {
            return "<tail>\n";
        }
    }

    static void helper(Logger log) {
        log.warning("from a helper");
    }

    public static void main(String[] args) {
        Logger root = Logger.getLogger("");
        for (Handler handler : root.getHandlers()) root.removeHandler(handler);
        Collect collect = new Collect();
        collect.setFormatter(new SimpleFormatter());
        root.addHandler(collect);

        Logger child = Logger.getLogger("a.b.c");
        Logger parent = Logger.getLogger("a");
        Logger middle = Logger.getLogger("a.b");
        System.out.println(child.getParent().getName() + " " + middle.getParent().getName() + " " + parent.getParent().getName().isEmpty() + " " + (Logger.getLogger("a.b") == middle));
        System.out.println(child.getLevel() + " " + root.getLevel() + " " + child.isLoggable(Level.INFO) + " " + child.isLoggable(Level.FINE));

        child.info("plain");
        child.fine("hidden");
        parent.setLevel(Level.FINEST);
        child.fine("now visible");
        child.log(Level.INFO, "one {0} two {1} three {2}", new Object[] { 1234567, -9876.54321, "x" });
        child.log(Level.INFO, "quoted '{0}' and it''s {0}", "arg");
        child.log(Level.INFO, "no digits {here}", "arg");
        child.log(Level.INFO, "missing {3} and null {0}", new Object[] { null });
        child.log(Level.INFO, "{0,number,integer} and {0,number}", 2.5);
        child.log(Level.WARNING, "failure", new IllegalStateException("bad"));
        child.logp(Level.INFO, "Somewhere", "else", "explicit");
        child.entering("Klass", "method", new Object[] { 1, "two" });
        child.exiting("Klass", "method", 3);
        child.throwing("Klass", "method", new RuntimeException("thrown"));
        helper(child);
        Runnable later = () -> child.info(() -> "lazy");
        later.run();

        parent.setUseParentHandlers(false);
        child.info("stops at a");
        parent.setUseParentHandlers(true);
        child.setFilter(record -> !record.getMessage().contains("secret"));
        child.info("a secret");
        child.info("public");
        child.setFilter(null);
        parent.setLevel(Level.OFF);
        child.severe("off");
        parent.setLevel(null);
        collect.setLevel(Level.WARNING);
        child.info("below the handler");
        child.warning("at the handler");
        for (String line : SEEN) System.out.println(line);

        System.out.println(Level.parse("WARNING") + " " + Level.parse("800") + " " + Level.parse("850").intValue() + " " + Level.parse("850").getName() + " " + Level.INFO.equals(Level.parse("INFO")));
        try {
            Level.parse("LOUD");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        LogRecord record = new LogRecord(Level.CONFIG, "made by hand");
        System.out.println(record.getSourceClassName() + " " + record.getLevel().getLocalizedName() + " " + (record.getSequenceNumber() > 0) + " " + record.getLongThreadID());
        System.out.println(Logger.getGlobal().getName() + " " + LogManager.getLogManager().getLogger("a.b").getName() + " " + LogManager.getLogManager().getLogger("nope"));
        StreamHandler out = new StreamHandler(System.out, new Stripped());
        Logger direct = Logger.getAnonymousLogger();
        direct.setUseParentHandlers(false);
        direct.addHandler(out);
        direct.info("first");
        direct.log(Level.SEVERE, "with a cause", new RuntimeException("outer", new Error("inner")));
        direct.fine("filtered by the handler's INFO level");
        out.close();
        direct.info("after close");
        System.out.println("System.out is closed now, so this never shows");

    }
}
