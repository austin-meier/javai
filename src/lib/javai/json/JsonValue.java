package javai.json;

import java.util.List;
import java.util.Map;

public sealed interface JsonValue {
    record JsonNull() implements JsonValue {
        public String toString() {
            return "null";
        }
    }

    record JsonBoolean(boolean value) implements JsonValue {
        public String toString() {
            return String.valueOf(value);
        }
    }

    record JsonNumber(String digits) implements JsonValue {
        public String toString() {
            return digits;
        }
    }

    record JsonString(String text) implements JsonValue {
        public String toString() {
            return Json.encode(text);
        }
    }

    record JsonArray(List<JsonValue> items) implements JsonValue {
        public String toString() {
            return Json.encode(items);
        }
    }

    record JsonObject(Map<String, JsonValue> fields) implements JsonValue {
        public String toString() {
            return Json.encode(fields);
        }
    }
}
