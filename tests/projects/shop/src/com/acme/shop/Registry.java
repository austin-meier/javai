package com.acme.shop;

import java.util.Set;
import java.util.LinkedHashSet;

final class Registry {
    private static final Set<String> NAMES = new LinkedHashSet<>();

    static {
        System.out.println("registry ready");
    }

    private Registry() {}

    static void add(String name) {
        NAMES.add(name);
    }

    static Set<String> names() {
        return NAMES;
    }
}
