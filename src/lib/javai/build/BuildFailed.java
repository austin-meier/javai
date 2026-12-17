package javai.build;

public final class BuildFailed extends RuntimeException {
    public BuildFailed(String message) {
        super(message);
    }
}
