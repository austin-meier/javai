package com.acme.money;

final class Format {
    static String money(Money money) {
        return String.format("%s%d.%02d", money.currency().symbol, money.cents() / 100, money.cents() % 100);
    }
}
