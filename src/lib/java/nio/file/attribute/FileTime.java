package java.nio.file.attribute;

import java.util.concurrent.TimeUnit;

public final class FileTime implements Comparable<FileTime> {
    private final long millis;

    private FileTime(long millis) {
        this.millis = millis;
    }

    public static FileTime from(long value, TimeUnit unit) {
        return new FileTime(unit.toMillis(value));
    }

    public static FileTime fromMillis(long value) {
        return new FileTime(value);
    }

    public long to(TimeUnit unit) {
        return unit.convert(millis, TimeUnit.MILLISECONDS);
    }

    public long toMillis() {
        return millis;
    }

    public boolean equals(Object other) {
        return other instanceof FileTime time && millis == time.millis;
    }

    public int hashCode() {
        return Long.hashCode(millis);
    }

    public int compareTo(FileTime other) {
        return Long.compare(millis, other.millis);
    }

    public String toString() {
        long days = Math.floorDiv(millis, 86_400_000L);
        long within = Math.floorMod(millis, 86_400_000L);
        long shifted = days + 719_468;
        long era = Math.floorDiv(shifted, 146_097);
        long dayOfEra = shifted - era * 146_097;
        long yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365;
        long dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
        long monthIndex = (5 * dayOfYear + 2) / 153;
        long day = dayOfYear - (153 * monthIndex + 2) / 5 + 1;
        long month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9;
        long year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0);
        StringBuilder text = new StringBuilder();
        text.append(year).append('-').append(twoDigits(month)).append('-').append(twoDigits(day));
        text.append('T').append(twoDigits(within / 3_600_000)).append(':').append(twoDigits(within / 60_000 % 60));
        text.append(':').append(twoDigits(within / 1000 % 60));
        long fraction = within % 1000;
        if (fraction != 0) {
            String digits = String.valueOf(1000 + fraction).substring(1);
            while (digits.endsWith("0")) digits = digits.substring(0, digits.length() - 1);
            text.append('.').append(digits);
        }
        return text.append('Z').toString();
    }

    private static String twoDigits(long value) {
        return value < 10 ? "0" + value : String.valueOf(value);
    }
}
