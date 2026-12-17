import javai.build.*;

Project project() {
    return Project.named("tested");
}

void verify(Build build) {
    build.test();
}
