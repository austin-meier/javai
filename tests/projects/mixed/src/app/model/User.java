package app.model;

import org.jspecify.annotations.Nullable;

public record User(String name, int age, @Nullable String nick) {}
