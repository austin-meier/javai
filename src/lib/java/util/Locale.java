package java.util;

public final class Locale implements Cloneable, java.io.Serializable {
    public static final Locale ROOT = new Locale("", "", "");
    public static final Locale ENGLISH = new Locale("en", "", "");
    public static final Locale US = new Locale("en", "US", "");
    public static final Locale UK = new Locale("en", "GB", "");
    public static final Locale CANADA = new Locale("en", "CA", "");
    public static final Locale FRENCH = new Locale("fr", "", "");
    public static final Locale FRANCE = new Locale("fr", "FR", "");
    public static final Locale GERMAN = new Locale("de", "", "");
    public static final Locale GERMANY = new Locale("de", "DE", "");

    private static Locale defaultLocale = US;

    private final String language;
    private final String country;
    private final String variant;

    public Locale(String language) {
        this(language, "", "");
    }

    public Locale(String language, String country) {
        this(language, country, "");
    }

    public Locale(String language, String country, String variant) {
        this.language = language.toLowerCase();
        this.country = country.toUpperCase();
        this.variant = Objects.requireNonNull(variant);
    }

    public static Locale of(String language) {
        return new Locale(language);
    }

    public static Locale of(String language, String country) {
        return new Locale(language, country);
    }

    public static Locale of(String language, String country, String variant) {
        return new Locale(language, country, variant);
    }

    public static Locale getDefault() {
        return defaultLocale;
    }

    public static void setDefault(Locale locale) {
        defaultLocale = Objects.requireNonNull(locale);
    }

    public static Locale forLanguageTag(String tag) {
        String[] parts = tag.split("-");
        return new Locale(parts[0].equals("und") ? "" : parts[0], parts.length > 1 ? parts[1] : "");
    }

    public String getLanguage() {
        return language;
    }

    public String getCountry() {
        return country;
    }

    public String getVariant() {
        return variant;
    }

    public String toLanguageTag() {
        String tag = language.isEmpty() ? "und" : language;
        return country.isEmpty() ? tag : tag + "-" + country;
    }

    public String toString() {
        if (country.isEmpty() && variant.isEmpty()) return language;
        String text = language + "_" + country;
        return variant.isEmpty() ? text : text + "_" + variant;
    }

    public boolean equals(Object other) {
        return other instanceof Locale locale && language.equals(locale.language) && country.equals(locale.country) && variant.equals(locale.variant);
    }

    public int hashCode() {
        return Objects.hash(language, country, variant);
    }
}
