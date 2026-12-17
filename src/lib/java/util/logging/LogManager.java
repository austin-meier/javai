package java.util.logging;

import java.util.ArrayList;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;

public class LogManager {
    public static final String LOGGING_MXBEAN_NAME = "java.util.logging:type=Logging";

    private static final LogManager manager = new LogManager();

    private final Map<String, Logger> loggers = new HashMap<>();
    private final Logger root;

    protected LogManager() {
        root = new Logger("", null);
        root.setLevel(Level.INFO);
        root.addHandler(new ConsoleHandler());
        loggers.put("", root);
    }

    public static LogManager getLogManager() {
        return manager;
    }

    Logger root() {
        return root;
    }

    synchronized Logger demandLogger(String name) {
        Logger existing = loggers.get(name);
        if (existing != null) return existing;
        Logger created = new Logger(name, null);
        addLogger(created);
        return created;
    }

    public synchronized boolean addLogger(Logger logger) {
        String name = logger.getName();
        if (name == null) throw new NullPointerException();
        if (loggers.containsKey(name)) return false;
        loggers.put(name, logger);
        logger.setParent(nearestAncestor(name));
        for (Logger other : loggers.values()) {
            if (other != logger && isAncestor(name, other.getName()) && isAncestor(other.getParent().getName(), name)) other.setParent(logger);
        }
        return true;
    }

    private Logger nearestAncestor(String name) {
        for (int dot = name.lastIndexOf('.'); dot > 0; dot = name.lastIndexOf('.', dot - 1)) {
            Logger found = loggers.get(name.substring(0, dot));
            if (found != null) return found;
        }
        return root;
    }

    private static boolean isAncestor(String ancestor, String name) {
        return ancestor.isEmpty() ? !name.isEmpty() : name.length() > ancestor.length() && name.startsWith(ancestor) && name.charAt(ancestor.length()) == '.';
    }

    public synchronized Logger getLogger(String name) {
        return loggers.get(name);
    }

    public synchronized Enumeration<String> getLoggerNames() {
        Iterator<String> names = new ArrayList<>(loggers.keySet()).iterator();
        return new Enumeration<>() {
            public boolean hasMoreElements() {
                return names.hasNext();
            }

            public String nextElement() {
                return names.next();
            }
        };
    }

    public String getProperty(String name) {
        return null;
    }

    public synchronized void reset() {
        for (Logger logger : loggers.values()) {
            for (Handler handler : logger.getHandlers()) {
                logger.removeHandler(handler);
                handler.close();
            }
            logger.setLevel(logger == root ? Level.INFO : null);
        }
    }
}
