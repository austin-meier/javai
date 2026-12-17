package java.util.logging;

import java.io.UnsupportedEncodingException;

public abstract class Handler {
    private Filter filter;
    private Formatter formatter;
    private Level level = Level.ALL;
    private ErrorManager errorManager = new ErrorManager();
    private String encoding;

    protected Handler() {}

    public abstract void publish(LogRecord record);

    public abstract void flush();

    public abstract void close() throws SecurityException;

    public synchronized void setFormatter(Formatter formatter) {
        this.formatter = java.util.Objects.requireNonNull(formatter);
    }

    public Formatter getFormatter() {
        return formatter;
    }

    public synchronized void setEncoding(String encoding) throws SecurityException, UnsupportedEncodingException {
        if (encoding != null && !encoding.equalsIgnoreCase("UTF-8") && !encoding.equalsIgnoreCase("UTF8")) throw new UnsupportedEncodingException(encoding);
        this.encoding = encoding;
    }

    public String getEncoding() {
        return encoding;
    }

    public synchronized void setFilter(Filter filter) {
        this.filter = filter;
    }

    public Filter getFilter() {
        return filter;
    }

    public synchronized void setErrorManager(ErrorManager errorManager) {
        this.errorManager = java.util.Objects.requireNonNull(errorManager);
    }

    public ErrorManager getErrorManager() {
        return errorManager;
    }

    protected void reportError(String message, Exception exception, int code) {
        errorManager.error(message, exception, code);
    }

    public synchronized void setLevel(Level level) {
        this.level = java.util.Objects.requireNonNull(level);
    }

    public Level getLevel() {
        return level;
    }

    public boolean isLoggable(LogRecord record) {
        int threshold = getLevel().intValue();
        if (record == null || record.getLevel().intValue() < threshold || threshold == Level.OFF.intValue()) return false;
        Filter test = getFilter();
        return test == null || test.isLoggable(record);
    }
}
