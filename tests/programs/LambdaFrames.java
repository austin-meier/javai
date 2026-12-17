import java.util.function.*;

public class LambdaFrames {
    static String where() {
        StackTraceElement frame = new Throwable().getStackTrace()[1];
        return frame.getClassName() + "." + frame.getMethodName();
    }

    static class Inner {
        Supplier<String> make() {
            return () -> where();
        }
    }

    Supplier<String> field = () -> where();

    static void other() {
        Runnable r = () -> System.out.println("other " + where());
        r.run();
    }

    public static void main(String[] args) {
        Function<String, Integer> length = String::length;
        Supplier<String> first = () -> where();
        Supplier<Supplier<String>> outer = () -> () -> where();
        Supplier<String> second = () -> where();
        System.out.println(first.get() + " " + outer.get().get() + " " + second.get() + " " + length.apply("x"));
        System.out.println(new Inner().make().get() + " " + new LambdaFrames().field.get());
        other();
        Runnable r = () -> {
            Supplier<String> nested = () -> where();
            System.out.println("block " + nested.get() + " " + where());
        };
        r.run();
    }
}
