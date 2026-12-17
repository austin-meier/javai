package javai.build;

import java.util.ArrayList;
import java.util.List;

public record Maven(String name, String version, String repository, List<String> excludes, boolean onlyForTests) implements Dependency {
    public static Maven of(String coordinates) {
        String[] parts = coordinates.split(":");
        if (parts.length != 3) throw new BuildFailed("Maven.of(\"" + coordinates + "\") should look like \"group:name:version\"");
        return new Maven(parts[0] + ":" + parts[1], parts[2], "", List.of(), false);
    }

    public Maven from(String repository) {
        return new Maven(name, version, repository, excludes, onlyForTests);
    }

    public Maven without(String name) {
        List<String> all = new ArrayList<>(excludes);
        all.add(name);
        return new Maven(this.name, version, repository, List.copyOf(all), onlyForTests);
    }

    public Maven forTests() {
        return new Maven(name, version, repository, excludes, true);
    }
}
