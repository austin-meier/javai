package com.acme.shop;

import com.acme.money.Money;

class Receipt {
    static String print(Order order) {
        StringBuilder out = new StringBuilder();
        for (Order.Line line : order.lines()) out.append(line.sku()).append(' ').append(line.total()).append("; ");
        return out.toString().trim();
    }
}
