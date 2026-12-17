package com.acme.money;

public record Money(long cents, Currency currency) {
    public static final Money ZERO = of(0);

    public static Money of(long cents) {
        return of(cents, Currency.USD);
    }

    public static Money of(long cents, Currency currency) {
        return new Money(cents, currency);
    }

    public Money times(int count) {
        return new Money(cents * count, currency);
    }

    @Override
    public String toString() {
        return Format.money(this);
    }
}
