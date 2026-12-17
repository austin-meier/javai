package javai.json;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import javai.json.JsonValue.JsonArray;
import javai.json.JsonValue.JsonBoolean;
import javai.json.JsonValue.JsonNull;
import javai.json.JsonValue.JsonNumber;
import javai.json.JsonValue.JsonObject;
import javai.json.JsonValue.JsonString;

final class JsonParser {
    private static final int DEEPEST = 500;

    private final String text;
    private int at;
    private int depth;

    JsonParser(String text) {
        this.text = text;
    }

    JsonValue parseDocument() {
        JsonValue value = parseValue();
        skipWhitespace();
        if (at < text.length()) throw unexpected();
        return value;
    }

    private JsonValue parseValue() {
        skipWhitespace();
        return switch (peek()) {
            case '{' -> parseObject();
            case '[' -> parseArray();
            case '"' -> new JsonString(parseString());
            case 't' -> parseWord("true", new JsonBoolean(true));
            case 'f' -> parseWord("false", new JsonBoolean(false));
            case 'n' -> parseWord("null", new JsonNull());
            case '-', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9' -> parseNumber();
            default -> throw unexpected();
        };
    }

    private JsonValue parseObject() {
        Map<String, JsonValue> fields = new LinkedHashMap<>();
        enter();
        if (!closes('}')) {
            do {
                skipWhitespace();
                if (peek() != '"') throw unexpected();
                String name = parseString();
                skipWhitespace();
                if (peek() != ':') throw unexpected();
                at++;
                fields.put(name, parseValue());
            } while (continues('}'));
        }
        depth--;
        return new JsonObject(fields);
    }

    private JsonValue parseArray() {
        List<JsonValue> items = new ArrayList<>();
        enter();
        if (!closes(']')) {
            do {
                items.add(parseValue());
            } while (continues(']'));
        }
        depth--;
        return new JsonArray(items);
    }

    private void enter() {
        at++;
        if (++depth > DEEPEST) throw problem("is nested too deeply");
    }

    private boolean closes(char close) {
        skipWhitespace();
        if (peek() != close) return false;
        at++;
        return true;
    }

    private boolean continues(char close) {
        if (closes(close)) return false;
        if (peek() != ',') throw unexpected();
        at++;
        return true;
    }

    private String parseString() {
        StringBuilder content = new StringBuilder();
        at++;
        while (true) {
            int plain = at;
            while (peek() != '"' && peek() != '\\' && peek() >= ' ') at++;
            content.append(text.substring(plain, at));
            char c = text.charAt(at++);
            if (c == '"') return content.toString();
            if (c < ' ') {
                at--;
                throw problem("has an unescaped control character");
            }
            content.append(parseEscape());
        }
    }

    private char parseEscape() {
        char c = peek();
        at++;
        return switch (c) {
            case '"', '\\', '/' -> c;
            case 'b' -> '\b';
            case 'f' -> '\f';
            case 'n' -> '\n';
            case 'r' -> '\r';
            case 't' -> '\t';
            case 'u' -> parseUnicode();
            default -> {
                at--;
                throw problem("has an invalid escape '\\" + c + "'");
            }
        };
    }

    private char parseUnicode() {
        int code = 0;
        for (int i = 0; i < 4; i++) {
            int digit = Character.digit(peek(), 16);
            if (digit < 0) throw problem("has an invalid unicode escape");
            code = code * 16 + digit;
            at++;
        }
        return (char) code;
    }

    private JsonValue parseNumber() {
        int start = at;
        if (is('-')) at++;
        if (is('0')) at++;
        else skipDigits();
        if (is('.')) {
            at++;
            skipDigits();
        }
        if (is('e') || is('E')) {
            at++;
            if (is('+') || is('-')) at++;
            skipDigits();
        }
        return new JsonNumber(text.substring(start, at));
    }

    private JsonValue parseWord(String word, JsonValue value) {
        if (!text.startsWith(word, at)) throw unexpected();
        at += word.length();
        return value;
    }

    private void skipDigits() {
        int start = at;
        while (at < text.length() && text.charAt(at) >= '0' && text.charAt(at) <= '9') at++;
        if (at == start) throw problem("needs a digit");
    }

    private void skipWhitespace() {
        while (is(' ') || is('\n') || is('\r') || is('\t')) at++;
    }

    private boolean is(char wanted) {
        return at < text.length() && text.charAt(at) == wanted;
    }

    private char peek() {
        if (at >= text.length()) throw problem("ends too early");
        return text.charAt(at);
    }

    private JsonException unexpected() {
        return problem("has an unexpected '" + peek() + "'");
    }

    private JsonException problem(String problem) {
        int line = 1;
        int column = 1;
        for (int i = 0; i < at; i++) {
            boolean newline = text.charAt(i) == '\n';
            line = newline ? line + 1 : line;
            column = newline ? 1 : column + 1;
        }
        return new JsonException(problem + " at " + line + ":" + column);
    }
}
