package javai.build;

public sealed interface Dependency permits Git, Maven {
    Dependency forTests();
}
