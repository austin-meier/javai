package com.acme.shop;

import static com.acme.money.Currency.symbolOf;

import com.acme.money.*;
import com.acme.shop.Order.Line;
import java.util.List;

public class App {
    public static void main(String[] args) {
        System.out.println("starting with " + args.length + " arguments: " + String.join("|", args));
        Order order = new Order(7, List.of(new Line("pen", 3, Money.of(125)), new Line("ink", 1, Money.of(999, Currency.EUR))));
        System.out.println(order.describe());
        System.out.println(Receipt.print(order) + " " + symbolOf(Currency.USD));
        System.out.println(new Discount(10).apply(Money.of(1000)));
        Visitor visitor = new Counter();
        order.accept(visitor);
        order.accept(visitor);
        System.out.println(visitor);
        System.out.println(com.acme.money.Money.ZERO + " " + Registry.names());
    }
}
