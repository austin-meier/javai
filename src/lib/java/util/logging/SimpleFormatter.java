package java.util.logging;

import java.io.PrintWriter;
import java.io.StringWriter;

public class SimpleFormatter extends Formatter {
    private static final String[] MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };

    public SimpleFormatter() {}

    @Override
    public String format(LogRecord record) {
        String source = record.getLoggerName();
        if (record.getSourceClassName() != null) {
            source = record.getSourceClassName();
            if (record.getSourceMethodName() != null) source += " " + record.getSourceMethodName();
        }
        String thrown = "";
        if (record.getThrown() != null) {
            StringWriter text = new StringWriter();
            PrintWriter writer = new PrintWriter(text);
            writer.println();
            record.getThrown().printStackTrace(writer);
            writer.close();
            thrown = text.toString();
        }
        return timestamp(record.getMillis()) + " " + source + "\n" + record.getLevel().getLocalizedName() + ": " + formatMessage(record) + thrown + "\n";
    }

    private static String timestamp(long millis) {
        long local = millis + java.lang.JavaiRuntime.offsetSeconds(millis) * 1000L;
        long days = Math.floorDiv(local, 86_400_000L);
        long secondOfDay = Math.floorMod(local, 86_400_000L) / 1000;
        long shifted = days + 719_468;
        long era = Math.floorDiv(shifted, 146_097);
        long dayOfEra = shifted - era * 146_097;
        long yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365;
        long dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
        long monthIndex = (5 * dayOfYear + 2) / 153;
        long day = dayOfYear - (153 * monthIndex + 2) / 5 + 1;
        long month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9;
        long year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0);
        long hour = secondOfDay / 3600;
        long clockHour = hour % 12 == 0 ? 12 : hour % 12;
        return MONTHS[(int) month - 1] + " " + twoDigits(day) + ", " + year + " " + clockHour + ":" + twoDigits(secondOfDay / 60 % 60) + ":" + twoDigits(secondOfDay % 60) + " " + (hour < 12 ? "AM" : "PM");
    }

    private static String twoDigits(long value) {
        return value < 10 ? "0" + value : Long.toString(value);
    }
}
