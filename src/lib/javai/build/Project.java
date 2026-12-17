package javai.build;

import java.util.List;
import org.jspecify.annotations.Nullable;

public record Project(
    String name,
    String version,
    @Nullable String main,
    List<String> sources,
    List<String> tests,
    List<String> comptimeInputs,
    List<Dependency> dependencies
) {
    public static Project named(String name) {
        return new Project(name, "0.0.0", null, List.of("src"), List.of("test"), List.of(), List.of());
    }

    public Project version(String version) {
        return new Project(name, version, main, sources, tests, comptimeInputs, dependencies);
    }

    public Project main(String className) {
        return new Project(name, version, className, sources, tests, comptimeInputs, dependencies);
    }

    public Project sources(String... folders) {
        return new Project(name, version, main, List.of(folders), tests, comptimeInputs, dependencies);
    }

    public Project tests(String... folders) {
        return new Project(name, version, main, sources, List.of(folders), comptimeInputs, dependencies);
    }

    public Project comptimeInputs(String... paths) {
        return new Project(name, version, main, sources, tests, List.of(paths), dependencies);
    }

    public Project deps(List<? extends Dependency> dependencies) {
        return new Project(name, version, main, sources, tests, comptimeInputs, List.copyOf(dependencies));
    }

    public Project deps(Dependency... dependencies) {
        return deps(List.of(dependencies));
    }
}
