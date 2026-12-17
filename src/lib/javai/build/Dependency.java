package javai.build;

public sealed interface Dependency permits Git {
    Dependency forTests();
}
