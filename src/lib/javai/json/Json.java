package javai.json;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import javai.Comptime;
import javai.json.JsonValue.JsonArray;
import javai.json.JsonValue.JsonBoolean;
import javai.json.JsonValue.JsonNull;
import javai.json.JsonValue.JsonNumber;
import javai.json.JsonValue.JsonObject;
import javai.json.JsonValue.JsonString;

public final class Json {
    private Json() {}

    public static <T> String encode(T value) {
        StringBuilder out = new StringBuilder();
        write(out, value);
        return out.toString();
    }

    public static <T> T decode(String json) {
        return read(parse(json));
    }

    public static JsonValue parse(String json) {
        return new JsonParser(json).parseDocument();
    }

    private static <T> void write(StringBuilder out, T value) {
        if (value == null) {
            out.append("null");
            return;
        }
        comptime switch (T) {
            case String, char, Character -> writeText(out, String.valueOf(value));
            case float, double, Float, Double -> {
                if (value - value != 0) throw new JsonException("can't hold " + value);
                out.append(value);
            }
            case boolean, byte, short, int, long, Boolean, Number -> out.append(value);
            case Enum<?> -> writeText(out, value.name());
            case JsonString -> writeText(out, value.text());
            case JsonArray -> write(out, value.items());
            case JsonObject -> write(out, value.fields());
            case JsonNull, JsonBoolean, JsonNumber -> out.append(value.toString());
            case Optional<var E> -> {
                if (value.isPresent()) write(out, value.get());
                else out.append("null");
            }
            case Map<String, var V> -> {
                out.append('{');
                String separator = "";
                for (Map.Entry<String, V> entry : value.entrySet()) {
                    out.append(separator);
                    writeText(out, entry.getKey());
                    out.append(':');
                    write(out, entry.getValue());
                    separator = ",";
                }
                out.append('}');
            }
            case Iterable<var E> -> {
                out.append('[');
                String separator = "";
                for (E element : value) {
                    out.append(separator);
                    write(out, element);
                    separator = ",";
                }
                out.append(']');
            }
            case var E[] -> {
                out.append('[');
                for (int i = 0; i < value.length; i++) {
                    if (i > 0) out.append(',');
                    write(out, value[i]);
                }
                out.append(']');
            }
            case Record -> {
                out.append('{');
                writeFields(out, value);
                out.append('}');
            }
            default -> {
                comptime if (T.permits().isEmpty()) Comptime.error("can't write " + T.name() + " as JSON");
                comptime for (var S : T.permits()) {
                    if (value instanceof S each) writeVariant(out, each);
                }
            }
        }
    }

    private static <T> void writeVariant(StringBuilder out, T value) {
        comptime switch (T) {
            case JsonValue, Enum<?> -> write(out, value);
            case Record -> {
                out.append("{\"type\":");
                writeText(out, T.simpleName());
                comptime if (!T.fields().isEmpty()) out.append(',');
                writeFields(out, value);
                out.append('}');
            }
            default -> Comptime.error("can't write " + T.name() + " as JSON; only records and enums can stand for a sealed type");
        }
    }

    private static <T> void writeFields(StringBuilder out, T value) {
        comptime for (var field : T.fields()) {
            comptime if (field.index() > 0) out.append(',');
            writeText(out, field.name());
            out.append(':');
            write(out, field.get(value));
        }
    }

    private static void writeText(StringBuilder out, String text) {
        out.append('"');
        for (char c : text.toCharArray()) {
            switch (c) {
                case '"' -> out.append("\\\"");
                case '\\' -> out.append("\\\\");
                case '\n' -> out.append("\\n");
                case '\r' -> out.append("\\r");
                case '\t' -> out.append("\\t");
                default -> {
                    if (c < ' ') out.append(String.format("\\u%04x", (int) c));
                    else out.append(c);
                }
            }
        }
        out.append('"');
    }

    private static <T> T read(JsonValue json) {
        comptime switch (T) {
            case boolean, byte, short, char, int, long, float, double, Optional<?>, JsonValue -> {}
            default -> {
                if (json instanceof JsonNull) return null;
            }
        }
        return comptime switch (T) {
            case boolean, Boolean -> readBoolean(json);
            case byte, Byte -> (byte) readWhole(json, Byte.MIN_VALUE, Byte.MAX_VALUE);
            case short, Short -> (short) readWhole(json, Short.MIN_VALUE, Short.MAX_VALUE);
            case int, Integer -> (int) readWhole(json, Integer.MIN_VALUE, Integer.MAX_VALUE);
            case long, Long -> readWhole(json, Long.MIN_VALUE, Long.MAX_VALUE);
            case float, Float -> (float) readDecimal(json);
            case double, Double, Number -> readDecimal(json);
            case char, Character -> readCharacter(json);
            case String -> readText(json);
            case Enum<?> -> Json.<T>readConstant(json);
            case JsonValue -> Json.<T>readJson(json);
            case Optional<var E> -> json instanceof JsonNull ? Optional.<E>empty() : Optional.<E>of(Json.<E>read(json));
            case Map<String, var V> -> Json.<V>readEntries(json);
            case Set<var E> -> new LinkedHashSet<E>(Json.<E>readItems(json));
            case Iterable<var E> -> Json.<E>readItems(json);
            case var E[] -> Json.<E>readArray(json);
            case Record -> Json.<T>readRecord(json);
            default -> Json.<T>readVariant(json);
        };
    }

    private static <T> T readRecord(JsonValue json) {
        JsonObject object = requireObject(json);
        return T.create(field -> Json.readField(object, field.name(), field.acceptsNull()));
    }

    private static <T> T readField(JsonObject object, String name, boolean acceptsNull) {
        JsonValue value = object.fields().get(name);
        try {
            comptime switch (T) {
                case Optional<?>, JsonValue -> {}
                default -> {
                    if (!acceptsNull && value == null) throw new JsonException("is missing");
                    if (!acceptsNull && value instanceof JsonNull) throw new JsonException("can't be null");
                }
            }
            return read(value == null ? new JsonNull() : value);
        } catch (JsonException problem) {
            throw problem.inside(name);
        }
    }

    private static <T> T readVariant(JsonValue json) {
        comptime if (T.permits().isEmpty()) Comptime.error("can't read JSON into " + T.name());
        List<String> names = new ArrayList<>();
        comptime for (var S : T.permits()) {
            comptime switch (S) {
                case Enum<?> -> {
                    for (S constant : S.values()) {
                        if (json instanceof JsonString(var text) && text.equals(constant.name())) return constant;
                        names.add(constant.name());
                    }
                }
                case Record -> {
                    if (json instanceof JsonObject(var fields) && fields.get("type") instanceof JsonString(var text) && text.equals(S.simpleName())) return Json.<S>readRecord(json);
                    names.add(S.simpleName());
                }
                default -> Comptime.error("can't read JSON into " + S.name() + "; only records and enums can stand for a sealed type");
            }
        }
        boolean typed = json instanceof JsonObject(var fields) && fields.containsKey("type");
        JsonValue given = typed ? requireObject(json).fields().get("type") : json;
        throw new JsonException("should be one of " + String.join(", ", names) + ", not " + describe(given));
    }

    private static <T> T readConstant(JsonValue json) {
        String text = readText(json);
        List<String> names = new ArrayList<>();
        for (T constant : T.values()) {
            if (constant.name().equals(text)) return constant;
            names.add(constant.name());
        }
        throw new JsonException("should be one of " + String.join(", ", names) + ", not " + describe(json));
    }

    private static <T> T readJson(JsonValue json) {
        if (json instanceof T exact) return exact;
        throw new JsonException("should be a " + T.name() + ", not " + describe(json));
    }

    private static <E> ArrayList<E> readItems(JsonValue json) {
        if (!(json instanceof JsonArray(var items))) throw new JsonException("should be a list, not " + describe(json));
        ArrayList<E> read = new ArrayList<E>(items.size());
        for (int i = 0; i < items.size(); i++) {
            try {
                read.add(Json.<E>read(items.get(i)));
            } catch (JsonException problem) {
                throw problem.inside("[" + i + "]");
            }
        }
        return read;
    }

    private static <E> E[] readArray(JsonValue json) {
        List<E> items = Json.<E>readItems(json);
        E[] array = new E[items.size()];
        for (int i = 0; i < array.length; i++) array[i] = items.get(i);
        return array;
    }

    private static <V> LinkedHashMap<String, V> readEntries(JsonValue json) {
        LinkedHashMap<String, V> read = new LinkedHashMap<String, V>();
        for (Map.Entry<String, JsonValue> entry : requireObject(json).fields().entrySet()) {
            try {
                read.put(entry.getKey(), Json.<V>read(entry.getValue()));
            } catch (JsonException problem) {
                throw problem.inside(entry.getKey());
            }
        }
        return read;
    }

    private static JsonObject requireObject(JsonValue json) {
        if (json instanceof JsonObject object) return object;
        throw new JsonException("should be an object, not " + describe(json));
    }

    private static boolean readBoolean(JsonValue json) {
        if (json instanceof JsonBoolean(var value)) return value;
        throw new JsonException("should be true or false, not " + describe(json));
    }

    private static String readText(JsonValue json) {
        if (json instanceof JsonString(var text)) return text;
        throw new JsonException("should be text, not " + describe(json));
    }

    private static char readCharacter(JsonValue json) {
        if (json instanceof JsonString(var text) && text.length() == 1) return text.charAt(0);
        throw new JsonException("should be a single character, not " + describe(json));
    }

    private static double readDecimal(JsonValue json) {
        if (!(json instanceof JsonNumber(var digits))) throw new JsonException("should be a number, not " + describe(json));
        double value = Double.parseDouble(digits);
        if (value - value != 0) throw new JsonException("is too big: " + digits);
        return value;
    }

    private static long readWhole(JsonValue json, long low, long high) {
        if (!(json instanceof JsonNumber(var digits)) || !isWhole(digits)) throw new JsonException("should be a whole number, not " + describe(json));
        try {
            long value = Long.parseLong(digits);
            if (value >= low && value <= high) return value;
        } catch (NumberFormatException tooBig) {
        }
        throw new JsonException("should be between " + low + " and " + high + ", not " + digits);
    }

    private static boolean isWhole(String digits) {
        for (char c : digits.toCharArray()) if (c != '-' && (c < '0' || c > '9')) return false;
        return true;
    }

    private static String describe(JsonValue json) {
        return switch (json) {
            case JsonObject _ -> "an object";
            case JsonArray _ -> "a list";
            default -> json.toString();
        };
    }
}
