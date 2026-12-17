package javai.build;

public final class Build {
    private final Project project;

    public Build(Project project) {
        this.project = project;
    }

    public Project project() {
        return project;
    }

    public void check() {
        if (step("check", new String[0]) != 0) throw new BuildFailed("check failed");
    }

    public void test(String... names) {
        if (step("test", names) != 0) throw new BuildFailed("tests failed");
    }

    public void run(String... arguments) {
        int code = step("run", arguments);
        if (code != 0) throw new BuildFailed("the program ended with exit code " + code);
    }

    public void exec(String... command) {
        if (command.length == 0) throw new IllegalArgumentException("exec needs a command");
        int code = step("exec", command);
        if (code == 127) throw new BuildFailed("can't start " + command[0]);
        if (code != 0) throw new BuildFailed(command[0] + " ended with exit code " + code);
    }

    private static native int step(String name, String[] arguments);
}
