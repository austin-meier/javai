import javai.build.*;

Project project() {
    return Project.named("custom").deps(deps());
}

List<Dependency> deps() {
    return List.of();
}

void test(Build build, String... names) {
    IO.println("setting up");
    build.test(names);
    IO.println("cleaning up");
}

void run(Build build) {
    build.run("hello");
}
