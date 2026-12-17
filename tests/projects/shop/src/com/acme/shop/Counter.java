package com.acme.shop;

class Counter implements Visitor {
    private int seen;

    public void visit(Order order, Order.Line line) {
        seen += line.quantity();
        Registry.add(line.sku());
    }

    public String toString() {
        return "saw " + seen;
    }
}
