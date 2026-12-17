package java.util;

public final class Formatter {
    private final StringBuilder out;

    public Formatter() {
        this(new StringBuilder());
    }

    public Formatter(StringBuilder out) {
        this.out = out;
    }

    public Formatter format(String format, Object... args) {
        int next = 0;
        int i = 0;
        while (i < format.length()) {
            char c = format.charAt(i);
            if (c != '%') {
                out.append(c);
                i++;
                continue;
            }
            int start = i;
            i++;
            int explicitIndex = -1;
            int digitsEnd = i;
            while (digitsEnd < format.length() && Character.isDigit(format.charAt(digitsEnd))) digitsEnd++;
            if (digitsEnd > i && digitsEnd < format.length() && format.charAt(digitsEnd) == '$') {
                explicitIndex = Integer.parseInt(format.substring(i, digitsEnd)) - 1;
                i = digitsEnd + 1;
            }
            String flags = "";
            while (i < format.length() && "-#+ 0,(".indexOf(format.charAt(i)) >= 0) {
                flags += format.charAt(i);
                i++;
            }
            int width = -1;
            int widthStart = i;
            while (i < format.length() && Character.isDigit(format.charAt(i))) i++;
            if (i > widthStart) width = Integer.parseInt(format.substring(widthStart, i));
            int precision = -1;
            if (i < format.length() && format.charAt(i) == '.') {
                i++;
                int precisionStart = i;
                while (i < format.length() && Character.isDigit(format.charAt(i))) i++;
                precision = Integer.parseInt(format.substring(precisionStart, i));
            }
            if (i >= format.length()) throw new UnknownFormatConversionException("%");
            char conversion = format.charAt(i);
            i++;
            String specifier = format.substring(start, i);
            if (conversion == 'n') {
                out.append('\n');
                continue;
            }
            if (conversion == '%') {
                out.append(pad("%", flags, width));
                continue;
            }
            int position = explicitIndex >= 0 ? explicitIndex : next++;
            if (position >= args.length) throw new MissingFormatArgumentException(specifier);
            out.append(pad(convert(conversion, args[position], flags, precision), flags, width));
        }
        return this;
    }

    private static String convert(char conversion, Object arg, String flags, int precision) {
        switch (conversion) {
            case 's':
            case 'S': {
                String text = String.valueOf(arg);
                if (precision >= 0 && precision < text.length()) text = text.substring(0, precision);
                return conversion == 'S' ? text.toUpperCase() : text;
            }
            case 'b':
            case 'B': {
                String text = arg == null ? "false" : arg instanceof Boolean value ? String.valueOf(value) : "true";
                return conversion == 'B' ? text.toUpperCase() : text;
            }
            case 'h':
                return arg == null ? "null" : Integer.toHexString(arg.hashCode());
            case 'c':
                if (arg == null) return "null";
                if (arg instanceof Character value) return String.valueOf(value.charValue());
                if (arg instanceof Integer value) return String.valueOf((char) value.intValue());
                throw new IllegalFormatConversionException(conversion, arg.getClass());
            case 'd':
                if (arg == null) return "null";
                return integral(conversion, arg, flags);
            case 'x':
            case 'X':
            case 'o': {
                if (arg == null) return "null";
                String text = radix(conversion, arg);
                return conversion == 'X' ? text.toUpperCase() : text;
            }
            case 'f':
            case 'e':
            case 'E':
                if (arg == null) return "null";
                return decimal(conversion, arg, flags, precision < 0 ? 6 : precision);
            default:
                throw new UnknownFormatConversionException(String.valueOf(conversion));
        }
    }

    private static long integralValue(char conversion, Object arg) {
        if (arg instanceof Integer value) return value.intValue();
        if (arg instanceof Long value) return value.longValue();
        if (arg instanceof Short value) return value.shortValue();
        if (arg instanceof Byte value) return value.byteValue();
        throw new IllegalFormatConversionException(conversion, arg.getClass());
    }

    private static String integral(char conversion, Object arg, String flags) {
        long value = integralValue(conversion, arg);
        String digits = value < 0 ? Long.toString(value).substring(1) : Long.toString(value);
        if (flags.indexOf(',') >= 0) digits = grouped(digits);
        return signed(value < 0, digits, flags);
    }

    private static String radix(char conversion, Object arg) {
        int shift = conversion == 'o' ? 3 : 4;
        long value;
        int bits;
        if (arg instanceof Integer number) {
            value = number.intValue() & 0xffffffffL;
            bits = 32;
        } else if (arg instanceof Long number) {
            value = number.longValue();
            bits = 64;
        } else if (arg instanceof Short number) {
            value = number.shortValue() & 0xffffL;
            bits = 16;
        } else if (arg instanceof Byte number) {
            value = number.byteValue() & 0xffL;
            bits = 8;
        } else {
            throw new IllegalFormatConversionException(conversion, arg.getClass());
        }
        if (value == 0) return "0";
        StringBuilder text = new StringBuilder();
        int mask = (1 << shift) - 1;
        for (int consumed = 0; consumed < bits && value != 0; consumed += shift) {
            text.append("0123456789abcdef".charAt((int) (value & mask)));
            value >>>= shift;
        }
        return text.reverse().toString();
    }

    private static String decimal(char conversion, Object arg, String flags, int precision) {
        double value;
        if (arg instanceof Double number) {
            value = number.doubleValue();
        } else if (arg instanceof Float number) {
            value = number.floatValue();
        } else {
            throw new IllegalFormatConversionException(conversion, arg.getClass());
        }
        if (Double.isNaN(value)) return "NaN";
        boolean negative = value < 0 || (value == 0 && 1 / value < 0);
        if (Double.isInfinite(value)) return negative ? "-Infinity" : flags.indexOf('+') >= 0 ? "+Infinity" : "Infinity";
        String text = conversion == 'e' || conversion == 'E' ? scientific(Math.abs(value), precision) : fixed(Math.abs(value), precision);
        if (conversion == 'E') text = text.toUpperCase();
        int point = text.indexOf('.');
        String whole = point < 0 ? text : text.substring(0, point);
        String fraction = point < 0 ? "" : text.substring(point);
        if (flags.indexOf(',') >= 0) whole = grouped(whole);
        return signed(negative, whole + fraction, flags);
    }

    private static final class Decimal {
        final StringBuilder digits = new StringBuilder();
        int point;

        Decimal(double magnitude) {
            String shortest = Double.toString(magnitude);
            int exponentAt = shortest.indexOf('E');
            String mantissa = exponentAt < 0 ? shortest : shortest.substring(0, exponentAt);
            int exponent = exponentAt < 0 ? 0 : Integer.parseInt(shortest.substring(exponentAt + 1));
            int dot = mantissa.indexOf('.');
            digits.append(mantissa, 0, dot).append(mantissa, dot + 1, mantissa.length());
            point = dot + exponent;
        }

        String roundTo(int keep) {
            while (digits.length() < keep + 1) digits.append('0');
            char[] kept = new char[keep];
            for (int i = 0; i < keep; i++) kept[i] = digits.charAt(i);
            if (digits.charAt(keep) < '5') return new String(kept);
            int i = keep - 1;
            while (i >= 0 && kept[i] == '9') {
                kept[i] = '0';
                i--;
            }
            if (i >= 0) {
                kept[i]++;
                return new String(kept);
            }
            return "1" + new String(kept);
        }
    }

    private static String fixed(double magnitude, int precision) {
        Decimal decimal = new Decimal(magnitude);
        while (decimal.point <= 0) {
            decimal.digits.insert(0, '0');
            decimal.point++;
        }
        String all = decimal.roundTo(decimal.point + precision);
        int wholeLength = all.length() - precision;
        String whole = all.substring(0, wholeLength);
        while (whole.length() > 1 && whole.charAt(0) == '0') whole = whole.substring(1);
        if (precision == 0) return whole;
        return whole + "." + all.substring(wholeLength);
    }

    private static String scientific(double magnitude, int precision) {
        int exponent = 0;
        String rounded;
        if (magnitude == 0) {
            rounded = "0".repeat(precision + 1);
        } else {
            Decimal decimal = new Decimal(magnitude);
            while (decimal.digits.charAt(0) == '0') {
                decimal.digits.deleteCharAt(0);
                decimal.point--;
            }
            rounded = decimal.roundTo(precision + 1);
            exponent = decimal.point - 1;
            if (rounded.length() > precision + 1) {
                rounded = rounded.substring(0, precision + 1);
                exponent++;
            }
        }
        String mantissa = precision == 0 ? rounded : rounded.charAt(0) + "." + rounded.substring(1);
        int size = Math.abs(exponent);
        return mantissa + "e" + (exponent < 0 ? "-" : "+") + (size < 10 ? "0" : "") + size;
    }

    private static String grouped(String digits) {
        StringBuilder text = new StringBuilder();
        int lead = digits.length() % 3;
        for (int i = 0; i < digits.length(); i++) {
            if (i > 0 && (i - lead) % 3 == 0) text.append(',');
            text.append(digits.charAt(i));
        }
        return text.toString();
    }

    private static String signed(boolean negative, String digits, String flags) {
        if (negative) return flags.indexOf('(') >= 0 ? "(" + digits + ")" : "-" + digits;
        if (flags.indexOf('+') >= 0) return "+" + digits;
        if (flags.indexOf(' ') >= 0) return " " + digits;
        return digits;
    }

    private static String pad(String text, String flags, int width) {
        if (width <= text.length()) return text;
        int missing = width - text.length();
        if (flags.indexOf('-') >= 0) return text + " ".repeat(missing);
        if (flags.indexOf('0') >= 0) {
            int signLength = text.length() > 0 && "+- (".indexOf(text.charAt(0)) >= 0 ? 1 : 0;
            return text.substring(0, signLength) + "0".repeat(missing) + text.substring(signLength);
        }
        return " ".repeat(missing) + text;
    }

    public String toString() {
        return out.toString();
    }
}
