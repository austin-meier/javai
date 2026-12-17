package java.util.logging;

final class MessageText {
    private MessageText() {}

    static String format(String pattern, Object[] arguments) {
        StringBuilder text = new StringBuilder();
        boolean quoted = false;
        int i = 0;
        while (i < pattern.length()) {
            char c = pattern.charAt(i);
            if (c == '\'') {
                if (i + 1 < pattern.length() && pattern.charAt(i + 1) == '\'') {
                    text.append('\'');
                    i += 2;
                } else {
                    quoted = !quoted;
                    i++;
                }
            } else if (c == '{' && !quoted) {
                int close = pattern.indexOf('}', i);
                if (close < 0) throw new IllegalArgumentException("Unmatched braces in the pattern.");
                text.append(argument(pattern.substring(i + 1, close), arguments));
                i = close + 1;
            } else {
                text.append(c);
                i++;
            }
        }
        return text.toString();
    }

    private static String argument(String spec, Object[] arguments) {
        int comma = spec.indexOf(',');
        String number = (comma < 0 ? spec : spec.substring(0, comma)).trim();
        String type = comma < 0 ? "" : spec.substring(comma + 1).trim();
        int index;
        try {
            index = Integer.parseInt(number);
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException("can't parse argument number: " + number);
        }
        if (index < 0) throw new IllegalArgumentException("negative argument number: " + index);
        if (index >= arguments.length) return "{" + index + "}";
        Object value = arguments[index];
        if (value == null) return "null";
        if (value instanceof Number amount && (type.isEmpty() || type.startsWith("number"))) {
            return type.equals("number,integer") || type.equals("number, integer") ? grouped(Math.rint(amount.doubleValue()), 0) : number(amount);
        }
        return value.toString();
    }

    private static String number(Number amount) {
        if (amount instanceof Integer || amount instanceof Long || amount instanceof Short || amount instanceof Byte) {
            long whole = amount.longValue();
            String digits = withCommas(Long.toString(Math.abs(whole)).replace("-", ""));
            return whole < 0 ? "-" + digits : digits;
        }
        return grouped(amount.doubleValue(), 3);
    }

    private static String grouped(double value, int fractionDigits) {
        if (Double.isNaN(value)) return "NaN";
        boolean negative = value < 0 || (value == 0 && 1 / value < 0);
        if (Double.isInfinite(value)) return negative ? "-\u221E" : "\u221E";
        double scale = Math.pow(10, fractionDigits);
        double scaled = Math.rint(Math.abs(value) * scale);
        String digits = String.format("%.0f", scaled);
        while (digits.length() <= fractionDigits) digits = "0" + digits;
        String whole = digits.substring(0, digits.length() - fractionDigits);
        String fraction = digits.substring(digits.length() - fractionDigits);
        while (fraction.endsWith("0")) fraction = fraction.substring(0, fraction.length() - 1);
        String text = withCommas(whole) + (fraction.isEmpty() ? "" : "." + fraction);
        return negative ? "-" + text : text;
    }

    private static String withCommas(String digits) {
        StringBuilder text = new StringBuilder();
        for (int i = 0; i < digits.length(); i++) {
            if (i > 0 && (digits.length() - i) % 3 == 0) text.append(',');
            text.append(digits.charAt(i));
        }
        return text.toString();
    }
}
