package javai.build;

public record Git(String url, String commit, String folder, boolean onlyForTests) implements Dependency {
    public static Git at(String url, String commit) {
        return new Git(url, commit, "", false);
    }

    public Git folder(String folder) {
        return new Git(url, commit, folder, onlyForTests);
    }

    public Git forTests() {
        return new Git(url, commit, folder, true);
    }
}
