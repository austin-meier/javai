import java.util.ArrayList;
import java.util.Collection;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.function.Function;
import java.util.function.UnaryOperator;

public class JsonParser {
    sealed interface JsonValue {}

    record JsonNull() implements JsonValue {}

    record JsonBoolean(boolean value) implements JsonValue {}

    record JsonNumber(double value) implements JsonValue {}

    record JsonString(String value) implements JsonValue {}

    record JsonArray(List<JsonValue> items) implements JsonValue {}

    record JsonObject(Map<String, JsonValue> fields) implements JsonValue {}

    sealed interface Step {}

    record Key(String name) implements Step {}

    record Index(int position) implements Step {}

    record Parsed<T>(T value, int end) {
        <R> Parsed<R> map(Function<? super T, ? extends R> change) {
            return new Parsed<>(change.apply(value), end);
        }
    }

    static class JsonException extends RuntimeException {
        JsonException(String problem, String text, int at) {
            super(problem + " at " + position(text, at));
        }

        private static String position(String text, int at) {
            int line = 1;
            int column = 1;
            for (int i = 0; i < at && i < text.length(); i++) {
                boolean newline = text.charAt(i) == '\n';
                line = newline ? line + 1 : line;
                column = newline ? 1 : column + 1;
            }
            return line + ":" + column;
        }
    }

    static JsonValue parse(String text) {
        Parsed<JsonValue> document = parseValue(text, 0);
        int end = skipWhitespace(text, document.end());
        if (end < text.length()) throw unexpected(text, end);
        return document.value();
    }

    private static Parsed<JsonValue> parseValue(String text, int from) {
        int at = skipWhitespace(text, from);
        return switch (peek(text, at)) {
            case '{' -> parseObject(text, at + 1);
            case '[' -> parseArray(text, at + 1);
            case '"' -> parseString(text, at + 1).map(JsonString::new);
            case 't' -> parseWord(text, at, "true", new JsonBoolean(true));
            case 'f' -> parseWord(text, at, "false", new JsonBoolean(false));
            case 'n' -> parseWord(text, at, "null", new JsonNull());
            case '-', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9' -> parseNumber(text, at);
            default -> throw unexpected(text, at);
        };
    }

    private static Parsed<JsonValue> parseObject(String text, int from) {
        Map<String, JsonValue> fields = new LinkedHashMap<>();
        int at = skipWhitespace(text, from);
        if (peek(text, at) == '}') return new Parsed<>(new JsonObject(fields), at + 1);
        while (true) {
            Parsed<String> name = parseString(text, expect(text, at, '"'));
            Parsed<JsonValue> field = parseValue(text, expect(text, name.end(), ':'));
            fields.put(name.value(), field.value());
            at = skipWhitespace(text, field.end());
            if (peek(text, at) == '}') return new Parsed<>(new JsonObject(fields), at + 1);
            at = expect(text, at, ',');
        }
    }

    private static Parsed<JsonValue> parseArray(String text, int from) {
        List<JsonValue> items = new ArrayList<>();
        int at = skipWhitespace(text, from);
        if (peek(text, at) == ']') return new Parsed<>(new JsonArray(items), at + 1);
        while (true) {
            Parsed<JsonValue> item = parseValue(text, at);
            items.add(item.value());
            at = skipWhitespace(text, item.end());
            if (peek(text, at) == ']') return new Parsed<>(new JsonArray(items), at + 1);
            at = expect(text, at, ',');
        }
    }

    private static Parsed<String> parseString(String text, int from) {
        StringBuilder content = new StringBuilder();
        int at = from;
        while (peek(text, at) != '"') {
            char c = text.charAt(at);
            if (c < ' ') throw new JsonException("unescaped control character", text, at);
            if (c == '\\') {
                Parsed<Character> escape = parseEscape(text, at + 1);
                content.append(escape.value());
                at = escape.end();
            } else {
                content.append(c);
                at++;
            }
        }
        return new Parsed<>(content.toString(), at + 1);
    }

    private static Parsed<Character> parseEscape(String text, int at) {
        char c = peek(text, at);
        return switch (c) {
            case '"', '\\', '/' -> new Parsed<>(c, at + 1);
            case 'b' -> new Parsed<>('\b', at + 1);
            case 'f' -> new Parsed<>('\f', at + 1);
            case 'n' -> new Parsed<>('\n', at + 1);
            case 'r' -> new Parsed<>('\r', at + 1);
            case 't' -> new Parsed<>('\t', at + 1);
            case 'u' -> new Parsed<>((char) hexDigits(text, at + 1), at + 5);
            default -> throw new JsonException("invalid escape '\\" + c + "'", text, at);
        };
    }

    private static int hexDigits(String text, int from) {
        int code = 0;
        for (int at = from; at < from + 4; at++) {
            int digit = Character.digit(peek(text, at), 16);
            if (digit < 0) throw new JsonException("invalid unicode escape", text, at);
            code = code * 16 + digit;
        }
        return code;
    }

    private static Parsed<JsonValue> parseNumber(String text, int start) {
        int whole = text.charAt(start) == '-' ? start + 1 : start;
        int at = peek(text, whole) == '0' ? whole + 1 : skipDigits(text, whole);
        if (isAt(text, at, '.')) at = skipDigits(text, at + 1);
        if (isAt(text, at, 'e') || isAt(text, at, 'E')) {
            boolean signed = isAt(text, at + 1, '+') || isAt(text, at + 1, '-');
            at = skipDigits(text, signed ? at + 2 : at + 1);
        }
        double value = Double.parseDouble(text.substring(start, at));
        if (Double.isInfinite(value)) throw new JsonException("number out of range", text, start);
        return new Parsed<>(new JsonNumber(value), at);
    }

    private static Parsed<JsonValue> parseWord(String text, int at, String word, JsonValue value) {
        if (!text.startsWith(word, at)) throw unexpected(text, at);
        return new Parsed<>(value, at + word.length());
    }

    private static int skipDigits(String text, int from) {
        int at = from;
        while (at < text.length() && isDigit(text.charAt(at))) at++;
        if (at == from) throw new JsonException("expected a digit", text, at);
        return at;
    }

    private static boolean isDigit(char c) {
        return c >= '0' && c <= '9';
    }

    private static int skipWhitespace(String text, int from) {
        int at = from;
        while (at < text.length() && " \t\r\n".indexOf(text.charAt(at)) >= 0) at++;
        return at;
    }

    private static int expect(String text, int from, char wanted) {
        int at = skipWhitespace(text, from);
        if (peek(text, at) != wanted) throw unexpected(text, at);
        return at + 1;
    }

    private static boolean isAt(String text, int at, char wanted) {
        return at < text.length() && text.charAt(at) == wanted;
    }

    private static char peek(String text, int at) {
        if (at >= text.length()) throw new JsonException("unexpected end of input", text, at);
        return text.charAt(at);
    }

    private static JsonException unexpected(String text, int at) {
        return new JsonException("unexpected '" + text.charAt(at) + "'", text, at);
    }

    static String render(JsonValue value) {
        return switch (value) {
            case JsonNull() -> "null";
            case JsonBoolean(boolean flag) -> String.valueOf(flag);
            case JsonNumber(double number) -> renderNumber(number);
            case JsonString(String text) -> quote(text);
            case JsonArray(List<JsonValue> items) -> join("[", items, ",", "]", JsonParser::render);
            case JsonObject(var fields) -> join("{", fields.entrySet(), ",", "}", JsonParser::renderField);
        };
    }

    private static String renderField(Map.Entry<String, JsonValue> field) {
        return quote(field.getKey()) + ":" + render(field.getValue());
    }

    static String pretty(JsonValue value) {
        return pretty(value, "");
    }

    private static String pretty(JsonValue value, String indent) {
        String deeper = indent + "  ";
        String separator = ",\n" + deeper;
        return switch (value) {
            case JsonArray(var items) when !items.isEmpty() ->
                join("[\n" + deeper, items, separator, "\n" + indent + "]", item -> pretty(item, deeper));
            case JsonObject(var fields) when !fields.isEmpty() ->
                join("{\n" + deeper, fields.entrySet(), separator, "\n" + indent + "}",
                    field -> quote(field.getKey()) + ": " + pretty(field.getValue(), deeper));
            default -> render(value);
        };
    }

    private static <T> String join(String open, Collection<T> items, String separator, String close, Function<? super T, String> render) {
        StringBuilder out = new StringBuilder(open);
        String between = "";
        for (T item : items) {
            out.append(between).append(render.apply(item));
            between = separator;
        }
        return out.append(close).toString();
    }

    private static String renderNumber(double number) {
        boolean whole = number == Math.rint(number) && Math.abs(number) < 1e15;
        return whole ? String.valueOf((long) number) : String.valueOf(number);
    }

    private static String quote(String text) {
        StringBuilder out = new StringBuilder("\"");
        for (char c : text.toCharArray()) out.append(escape(c));
        return out.append('"').toString();
    }

    private static String escape(char c) {
        return switch (c) {
            case '"' -> "\\\"";
            case '\\' -> "\\\\";
            case '\n' -> "\\n";
            case '\r' -> "\\r";
            case '\t' -> "\\t";
            default -> c < ' ' || c > '~' ? String.format("\\u%04x", (int) c) : String.valueOf(c);
        };
    }

    static Optional<JsonValue> find(JsonValue root, Step... path) {
        Optional<JsonValue> found = Optional.of(root);
        for (Step step : path) found = found.flatMap(value -> child(value, step));
        return found;
    }

    private record Lookup(JsonValue value, Step step) {}

    private static Optional<JsonValue> child(JsonValue value, Step step) {
        return switch (new Lookup(value, step)) {
            case Lookup(JsonObject(var fields), Key(var name)) -> Optional.ofNullable(fields.get(name));
            case Lookup(JsonArray(var items), Index(var at)) when at >= 0 && at < items.size() -> Optional.of(items.get(at));
            case Lookup(_, _) -> Optional.empty();
        };
    }

    static JsonValue transform(JsonValue value, UnaryOperator<JsonValue> change) {
        JsonValue rebuilt = switch (value) {
            case JsonArray(var items) -> {
                List<JsonValue> changed = new ArrayList<>();
                for (JsonValue item : items) changed.add(transform(item, change));
                yield new JsonArray(changed);
            }
            case JsonObject(var fields) -> {
                Map<String, JsonValue> changed = new LinkedHashMap<>();
                fields.forEach((name, field) -> changed.put(name, transform(field, change)));
                yield new JsonObject(changed);
            }
            case JsonNull leaf -> leaf;
            case JsonBoolean leaf -> leaf;
            case JsonNumber leaf -> leaf;
            case JsonString leaf -> leaf;
        };
        return change.apply(rebuilt);
    }

    static int depth(JsonValue value) {
        Collection<JsonValue> children = switch (value) {
            case JsonArray(var items) -> items;
            case JsonObject(var fields) -> fields.values();
            case JsonNull _, JsonBoolean _, JsonNumber _, JsonString _ -> List.of();
        };
        int deepest = 0;
        for (JsonValue child : children) deepest = Math.max(deepest, depth(child));
        return deepest + 1;
    }

    static String describe(JsonValue value) {
        return switch (value) {
            case JsonNull() -> "nothing";
            case JsonBoolean(var flag) when flag -> "yes";
            case JsonBoolean(_) -> "no";
            case JsonNumber(var number) when number < 0 -> "negative " + renderNumber(-number);
            case JsonNumber(var number) -> "number " + renderNumber(number);
            case JsonString(var text) when text.isEmpty() -> "empty text";
            case JsonString(var text) -> "text of " + text.length();
            case JsonArray(var items) -> "array of " + items.size();
            case JsonObject(var fields) -> "object with " + fields.keySet();
        };
    }

    static String outcome(String text) {
        try {
            return render(parse(text));
        } catch (JsonException problem) {
            return problem.getMessage();
        }
    }

    public static void main(String[] args) {
        String order = """
            {
              "id": 1042,
              "customer": { "name": "Ada \\"Countess\\" Lovelace", "vip": true, "notes": null },
              "lines": [
                { "sku": "ENV-10", "quantity": 250, "price": 0.125 },
                { "sku": "FLD\\u002d7", "quantity": 4, "price": 12.5e1 }
              ],
              "tags": [],
              "discount": -3.75,
              "unicode": "caf\\u00e9 \\t tab",
              "extra": {}
            }
            """;
        JsonValue parsed = parse(order);
        System.out.println(render(parsed));
        System.out.println(pretty(parsed));
        System.out.println(parsed.equals(parse(pretty(parsed))) + " " + (parsed.hashCode() == parse(render(parsed)).hashCode()));
        System.out.println("depth " + depth(parsed));

        System.out.println(find(parsed, new Key("customer"), new Key("name")).map(JsonParser::render).orElse("missing"));
        System.out.println(find(parsed, new Key("lines"), new Index(1), new Key("sku")));
        System.out.println(find(parsed, new Key("lines"), new Index(2)).map(JsonParser::render).orElse("missing"));
        System.out.println(find(parsed, new Key("id"), new Key("nope")).isPresent());

        JsonValue doubled = transform(parsed, value -> value instanceof JsonNumber(var number) ? new JsonNumber(number * 2) : value);
        System.out.println(render(doubled));
        if (parsed instanceof JsonObject(var fields) && fields.get("lines") instanceof JsonArray(var lines)) {
            double total = 0;
            for (JsonValue line : lines) {
                if (line instanceof JsonObject(var item)
                    && item.get("quantity") instanceof JsonNumber(var quantity)
                    && item.get("price") instanceof JsonNumber(var price)) total += quantity * price;
            }
            System.out.println("total " + total);
            fields.forEach((name, value) -> System.out.println(name + ": " + describe(value)));
        }

        for (String text : List.of("0", "-0.5e-3", "1e400", "\"\"", " [1 , [2,[3]] ] ", "{\"a\":1,\"a\":2}", "12345678901234567890")) {
            System.out.println(text + " => " + outcome(text));
        }
        for (String text : List.of("", "[1,]", "{\"a\" 1}", "tru", "01", "1.", "-", "\"abc", "\"\\x\"", "\"\\u12g4\"", "[1\n,\n  2 3]", "{a:1}", "nullx", "\"a\tb\"")) {
            System.out.println(outcome(text));
        }
    }
}
