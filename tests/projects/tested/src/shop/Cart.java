package shop;

import java.util.ArrayList;
import java.util.List;

public class Cart {
    public record Line(String sku, int quantity, double price) {}

    public record Receipt(List<Line> lines, double total) {}

    enum Size { SMALL, LARGE }

    private final List<Line> lines = new ArrayList<>();

    void add(String sku, int quantity, double price) {
        if (quantity <= 0) throw new IllegalArgumentException("quantity has to be positive, not " + quantity);
        lines.add(new Line(sku, quantity, price));
    }

    int count() {
        int count = 0;
        for (Line line : lines) count += line.quantity();
        return count;
    }

    Receipt receipt() {
        double total = 0;
        for (Line line : lines) total += line.quantity() * line.price();
        return new Receipt(List.copyOf(lines), total);
    }
}
