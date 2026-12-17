package com.acme.shop;

import com.acme.money.Money;
import java.util.List;

public record Order(int id, List<Line> lines) {
    public record Line(String sku, int quantity, Money price) {
        Money total() {
            return price.times(quantity);
        }
    }

    String describe() {
        return "order " + id + " with " + lines.size() + " lines";
    }

    void accept(Visitor visitor) {
        for (Line line : lines) visitor.visit(this, line);
    }
}

interface Visitor {
    void visit(Order order, Order.Line line);
}
