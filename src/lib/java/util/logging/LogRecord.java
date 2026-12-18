package java.util.logging;

public class LogRecord implements java.io.Serializable {
    private static long nextSequenceNumber;

    private Level level;
    private long sequenceNumber;
    private String sourceClassName;
    private String sourceMethodName;
    private String message;
    private long threadId = Thread.currentThread().threadId();
    private long millis;
    private Throwable thrown;
    private String loggerName;
    private String resourceBundleName;
    private Object[] parameters;
    private boolean needToInferCaller = true;

    public LogRecord(Level level, String message) {
        this.level = java.util.Objects.requireNonNull(level);
        this.message = message;
        this.sequenceNumber = nextSequenceNumber++;
        this.millis = System.currentTimeMillis();
    }

    public String getLoggerName() {
        return loggerName;
    }

    public void setLoggerName(String name) {
        loggerName = name;
    }

    public String getResourceBundleName() {
        return resourceBundleName;
    }

    public void setResourceBundleName(String name) {
        resourceBundleName = name;
    }

    public Level getLevel() {
        return level;
    }

    public void setLevel(Level level) {
        this.level = java.util.Objects.requireNonNull(level);
    }

    public long getSequenceNumber() {
        return sequenceNumber;
    }

    public void setSequenceNumber(long sequenceNumber) {
        this.sequenceNumber = sequenceNumber;
    }

    public String getSourceClassName() {
        if (needToInferCaller) inferCaller();
        return sourceClassName;
    }

    public void setSourceClassName(String sourceClassName) {
        this.sourceClassName = sourceClassName;
        needToInferCaller = false;
    }

    public String getSourceMethodName() {
        if (needToInferCaller) inferCaller();
        return sourceMethodName;
    }

    public void setSourceMethodName(String sourceMethodName) {
        this.sourceMethodName = sourceMethodName;
        needToInferCaller = false;
    }

    public String getMessage() {
        return message;
    }

    public void setMessage(String message) {
        this.message = message;
    }

    public Object[] getParameters() {
        return parameters;
    }

    public void setParameters(Object[] parameters) {
        this.parameters = parameters;
    }

    @Deprecated
    public int getThreadID() {
        return (int) threadId;
    }

    @Deprecated
    public void setThreadID(int threadId) {
        this.threadId = threadId;
    }

    public long getLongThreadID() {
        return threadId;
    }

    public LogRecord setLongThreadID(long threadId) {
        this.threadId = threadId;
        return this;
    }

    public long getMillis() {
        return millis;
    }

    @Deprecated
    public void setMillis(long millis) {
        this.millis = millis;
    }

    public Throwable getThrown() {
        return thrown;
    }

    public void setThrown(Throwable thrown) {
        this.thrown = thrown;
    }

    private void inferCaller() {
        needToInferCaller = false;
        boolean lookingForLogger = true;
        for (StackTraceElement frame : new Throwable().getStackTrace()) {
            String name = frame.getClassName();
            boolean inLogger = name.equals("java.util.logging.Logger");
            if (lookingForLogger) {
                if (inLogger) lookingForLogger = false;
            } else if (!inLogger) {
                sourceClassName = name;
                sourceMethodName = frame.getMethodName();
                return;
            }
        }
    }
}
