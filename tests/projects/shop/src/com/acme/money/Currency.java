package com.acme.money;

public enum Currency {
    USD("$"), EUR("€");

    final String symbol;

    Currency(String symbol) {
        this.symbol = symbol;
    }

    public static String symbolOf(Currency currency) {
        return currency.symbol;
    }
}
