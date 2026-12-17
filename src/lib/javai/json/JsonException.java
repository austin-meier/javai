package javai.json;

public final class JsonException extends RuntimeException {
    private final String path;
    private final String problem;

    JsonException(String problem) {
        this("", problem);
    }

    private JsonException(String path, String problem) {
        super((path.isEmpty() ? "the JSON" : path) + " " + problem);
        this.path = path;
        this.problem = problem;
    }

    JsonException inside(String step) {
        boolean joined = path.isEmpty() || path.startsWith("[");
        return new JsonException(step + (joined ? path : "." + path), problem);
    }
}
