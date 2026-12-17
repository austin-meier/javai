package com.acme.shop;

import com.acme.money.Money;

record Discount(int percent) {
    Money apply(Money price) {
        return new Money(price.cents() - price.cents() * percent / 100, price.currency());
    }
}
