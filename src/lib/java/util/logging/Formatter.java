package java.util.logging;

public abstract class Formatter {
    protected Formatter() {}

    public abstract String format(LogRecord record);

    public String getHead(Handler handler) {
        return "";
    }

    public String getTail(Handler handler) {
        return "";
    }

    public String formatMessage(LogRecord record) {
        String format = record.getMessage();
        Object[] parameters = record.getParameters();
        if (format == null || parameters == null || parameters.length == 0) return format;
        for (int index = format.indexOf('{'); index > -1 && index < format.length() - 1; index = format.indexOf('{', index + 1)) {
            char digit = format.charAt(index + 1);
            if (digit >= '0' && digit <= '9') {
                try {
                    return MessageText.format(format, parameters);
                } catch (IllegalArgumentException e) {
                    return format;
                }
            }
        }
        return format;
    }
}
