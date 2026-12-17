package javai.build;

import java.util.List;
import org.jspecify.annotations.Nullable;

public record Project(String name, String version, @Nullable String main, List<String> sources, List<String> tests, List<String> comptimeInputs) {
    public static Project named(String name) {
        return new Project(name, "0.0.0", null, List.of("src"), List.of("test"), List.of());
    }

    public Project version(String version) {
        return new Project(name, version, main, sources, tests, comptimeInputs);
    }

    public Project main(String className) {
        return new Project(name, version, className, sources, tests, comptimeInputs);
    }

    public Project sources(String... folders) {
        return new Project(name, version, main, List.of(folders), tests, comptimeInputs);
    }

    public Project tests(String... folders) {
        return new Project(name, version, main, sources, List.of(folders), comptimeInputs);
    }

    public Project comptimeInputs(String... paths) {
        return new Project(name, version, main, sources, tests, List.of(paths));
    }
}
