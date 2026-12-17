import javai.build.*;

Project project() {
    return Project.named("tasks")
        .version("1.2.3")
        .main("app.Main")
        .comptimeInputs("schemas/");
}

void greet(String name, int times) {
    for (int i = 0; i < times; i++) IO.println("hello " + name);
}

void release(Build build, String... notes) {
    build.check();
    build.run("from", "release");
    build.exec("test", "-f", "schemas/order.sql");
    IO.println(title(build.project()) + " released: " + String.join(" ", notes));
}

void broken(Build build) {
    build.exec("sh", "-c", "exit 3");
    IO.println("never printed");
}

void crash() {
    throw new IllegalStateException("boom");
}

private String title(Project project) {
    return project.name() + " " + project.version();
}
