package java.util.logging;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Supplier;

public class Logger {
    public static final String GLOBAL_LOGGER_NAME = "global";

    private final String name;
    private final String resourceBundleName;
    private final List<Handler> handlers = new ArrayList<>();
    private Level level;
    private Logger parent;
    private boolean useParentHandlers = true;
    private Filter filter;

    protected Logger(String name, String resourceBundleName) {
        this.name = name;
        this.resourceBundleName = resourceBundleName;
    }

    public static Logger getLogger(String name) {
        return LogManager.getLogManager().demandLogger(java.util.Objects.requireNonNull(name));
    }

    public static Logger getLogger(String name, String resourceBundleName) {
        return getLogger(name);
    }

    public static final Logger getGlobal() {
        return getLogger(GLOBAL_LOGGER_NAME);
    }

    public static Logger getAnonymousLogger() {
        Logger anonymous = new Logger(null, null);
        anonymous.parent = LogManager.getLogManager().root();
        return anonymous;
    }

    public static Logger getAnonymousLogger(String resourceBundleName) {
        return getAnonymousLogger();
    }

    public String getName() {
        return name;
    }

    public String getResourceBundleName() {
        return resourceBundleName;
    }

    public Logger getParent() {
        return parent;
    }

    public void setParent(Logger parent) {
        this.parent = java.util.Objects.requireNonNull(parent);
    }

    public Level getLevel() {
        return level;
    }

    public void setLevel(Level level) {
        this.level = level;
    }

    public boolean isLoggable(Level level) {
        int threshold = effectiveLevel().intValue();
        return level.intValue() >= threshold && threshold != Level.OFF.intValue();
    }

    private Level effectiveLevel() {
        for (Logger logger = this; logger != null; logger = logger.parent) {
            if (logger.level != null) return logger.level;
        }
        return Level.INFO;
    }

    public void setFilter(Filter filter) {
        this.filter = filter;
    }

    public Filter getFilter() {
        return filter;
    }

    public void addHandler(Handler handler) {
        handlers.add(java.util.Objects.requireNonNull(handler));
    }

    public void removeHandler(Handler handler) {
        if (handler != null) handlers.remove(handler);
    }

    public Handler[] getHandlers() {
        Handler[] copy = new Handler[handlers.size()];
        for (int i = 0; i < copy.length; i++) copy[i] = handlers.get(i);
        return copy;
    }

    public void setUseParentHandlers(boolean useParentHandlers) {
        this.useParentHandlers = useParentHandlers;
    }

    public boolean getUseParentHandlers() {
        return useParentHandlers;
    }

    public void log(LogRecord record) {
        if (!isLoggable(record.getLevel())) return;
        if (filter != null && !filter.isLoggable(record)) return;
        for (Logger logger = this; logger != null; logger = logger.useParentHandlers ? logger.parent : null) {
            for (Handler handler : logger.getHandlers()) handler.publish(record);
        }
    }

    private void doLog(LogRecord record) {
        record.setLoggerName(name);
        log(record);
    }

    private void doLog(Level level, String message, Object[] parameters, Throwable thrown) {
        LogRecord record = new LogRecord(level, message);
        record.setParameters(parameters);
        record.setThrown(thrown);
        doLog(record);
    }

    private void doLogp(Level level, String sourceClass, String sourceMethod, String message, Object[] parameters, Throwable thrown) {
        LogRecord record = new LogRecord(level, message);
        record.setSourceClassName(sourceClass);
        record.setSourceMethodName(sourceMethod);
        record.setParameters(parameters);
        record.setThrown(thrown);
        doLog(record);
    }

    public void log(Level level, String message) {
        if (isLoggable(level)) doLog(level, message, null, null);
    }

    public void log(Level level, Supplier<String> messageSupplier) {
        if (isLoggable(level)) doLog(level, messageSupplier.get(), null, null);
    }

    public void log(Level level, String message, Object parameter) {
        if (isLoggable(level)) doLog(level, message, new Object[] { parameter }, null);
    }

    public void log(Level level, String message, Object[] parameters) {
        if (isLoggable(level)) doLog(level, message, parameters, null);
    }

    public void log(Level level, String message, Throwable thrown) {
        if (isLoggable(level)) doLog(level, message, null, thrown);
    }

    public void log(Level level, Throwable thrown, Supplier<String> messageSupplier) {
        if (isLoggable(level)) doLog(level, messageSupplier.get(), null, thrown);
    }

    public void logp(Level level, String sourceClass, String sourceMethod, String message) {
        if (isLoggable(level)) doLogp(level, sourceClass, sourceMethod, message, null, null);
    }

    public void logp(Level level, String sourceClass, String sourceMethod, Supplier<String> messageSupplier) {
        if (isLoggable(level)) doLogp(level, sourceClass, sourceMethod, messageSupplier.get(), null, null);
    }

    public void logp(Level level, String sourceClass, String sourceMethod, String message, Object parameter) {
        if (isLoggable(level)) doLogp(level, sourceClass, sourceMethod, message, new Object[] { parameter }, null);
    }

    public void logp(Level level, String sourceClass, String sourceMethod, String message, Object[] parameters) {
        if (isLoggable(level)) doLogp(level, sourceClass, sourceMethod, message, parameters, null);
    }

    public void logp(Level level, String sourceClass, String sourceMethod, String message, Throwable thrown) {
        if (isLoggable(level)) doLogp(level, sourceClass, sourceMethod, message, null, thrown);
    }

    public void logp(Level level, String sourceClass, String sourceMethod, Throwable thrown, Supplier<String> messageSupplier) {
        if (isLoggable(level)) doLogp(level, sourceClass, sourceMethod, messageSupplier.get(), null, thrown);
    }

    public void entering(String sourceClass, String sourceMethod) {
        logp(Level.FINER, sourceClass, sourceMethod, "ENTRY");
    }

    public void entering(String sourceClass, String sourceMethod, Object parameter) {
        logp(Level.FINER, sourceClass, sourceMethod, "ENTRY {0}", parameter);
    }

    public void entering(String sourceClass, String sourceMethod, Object[] parameters) {
        if (!isLoggable(Level.FINER)) return;
        String message = "ENTRY";
        if (parameters == null) {
            logp(Level.FINER, sourceClass, sourceMethod, message);
            return;
        }
        for (int i = 0; i < parameters.length; i++) message += " {" + i + "}";
        logp(Level.FINER, sourceClass, sourceMethod, message, parameters);
    }

    public void exiting(String sourceClass, String sourceMethod) {
        logp(Level.FINER, sourceClass, sourceMethod, "RETURN");
    }

    public void exiting(String sourceClass, String sourceMethod, Object result) {
        logp(Level.FINER, sourceClass, sourceMethod, "RETURN {0}", result);
    }

    public void throwing(String sourceClass, String sourceMethod, Throwable thrown) {
        if (isLoggable(Level.FINER)) doLogp(Level.FINER, sourceClass, sourceMethod, "THROW", null, thrown);
    }

    public void severe(String message) {
        log(Level.SEVERE, message);
    }

    public void warning(String message) {
        log(Level.WARNING, message);
    }

    public void info(String message) {
        log(Level.INFO, message);
    }

    public void config(String message) {
        log(Level.CONFIG, message);
    }

    public void fine(String message) {
        log(Level.FINE, message);
    }

    public void finer(String message) {
        log(Level.FINER, message);
    }

    public void finest(String message) {
        log(Level.FINEST, message);
    }

    public void severe(Supplier<String> messageSupplier) {
        log(Level.SEVERE, messageSupplier);
    }

    public void warning(Supplier<String> messageSupplier) {
        log(Level.WARNING, messageSupplier);
    }

    public void info(Supplier<String> messageSupplier) {
        log(Level.INFO, messageSupplier);
    }

    public void config(Supplier<String> messageSupplier) {
        log(Level.CONFIG, messageSupplier);
    }

    public void fine(Supplier<String> messageSupplier) {
        log(Level.FINE, messageSupplier);
    }

    public void finer(Supplier<String> messageSupplier) {
        log(Level.FINER, messageSupplier);
    }

    public void finest(Supplier<String> messageSupplier) {
        log(Level.FINEST, messageSupplier);
    }
}
