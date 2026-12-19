import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CancellationException;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionException;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicInteger;

public class Futures {
    static String status(CompletableFuture<?> future) {
        String text = future.toString();
        return text.substring(text.indexOf('['));
    }

    static void pause(long millis) {
        try {
            Thread.sleep(millis);
        } catch (InterruptedException e) {
            throw new IllegalStateException(e);
        }
    }

    static CompletableFuture<Integer> price(String item, long delay, ExecutorService pool) {
        return CompletableFuture.supplyAsync(() -> {
            pause(delay);
            return item.length() * 10;
        }, pool);
    }

    public static void main(String[] args) throws Exception {
        pipelines();
        failures();
        combinators();
        timing();
        ordering();
    }

    static void pipelines() throws Exception {
        ExecutorService pool = Executors.newFixedThreadPool(3);
        CompletableFuture<String> greeting = CompletableFuture.supplyAsync(() -> "hello", pool)
                .thenApply(String::toUpperCase)
                .thenApplyAsync(text -> text + "!", pool)
                .thenCompose(text -> CompletableFuture.supplyAsync(() -> text + " " + text.length(), pool));
        System.out.println(greeting.get());

        CompletableFuture<Integer> total = price("apple", 30, pool).thenCombine(price("kiwi", 10, pool), Integer::sum);
        System.out.println("total " + total.join());

        List<CompletableFuture<Integer>> prices = new ArrayList<>();
        for (String item : List.of("a", "bb", "ccc", "dddd")) prices.add(price(item, 40 - item.length() * 10L, pool));
        CompletableFuture<Void> all = CompletableFuture.allOf(prices.toArray(new CompletableFuture<?>[0]));
        List<Integer> collected = all.thenApply(ignored -> {
            List<Integer> values = new ArrayList<>();
            for (CompletableFuture<Integer> each : prices) values.add(each.join());
            return values;
        }).join();
        System.out.println(collected + " " + all.join());

        CompletableFuture<Object> fastest = CompletableFuture.anyOf(price("slow", 80, pool), price("fast!", 5, pool));
        System.out.println("fastest " + fastest.join());

        StringBuilder log = new StringBuilder();
        CompletableFuture.completedFuture(3)
                .thenAccept(value -> log.append("accept ").append(value))
                .thenRun(() -> log.append(", run"))
                .thenAcceptBoth(CompletableFuture.completedFuture("x"), (none, x) -> log.append(", both ").append(x))
                .runAfterBoth(CompletableFuture.completedFuture(1), () -> log.append(", after both"))
                .join();
        System.out.println(log);

        CompletableFuture<String> never = new CompletableFuture<>();
        System.out.println(CompletableFuture.completedFuture("left").applyToEither(never, String::length).join()
                + " " + never.acceptEither(CompletableFuture.completedFuture("right"), value -> log.append(" ").append(value)).isDone()
                + " " + never.runAfterEither(CompletableFuture.completedFuture(0), () -> {}).isDone());

        AtomicInteger counter = new AtomicInteger();
        List<CompletableFuture<Void>> bumps = new ArrayList<>();
        for (int i = 0; i < 100; i++) bumps.add(CompletableFuture.runAsync(counter::incrementAndGet, pool));
        CompletableFuture.allOf(bumps.toArray(new CompletableFuture<?>[0])).join();
        System.out.println("ran " + counter);

        String worker = CompletableFuture.supplyAsync(() -> Thread.currentThread().getName() + " daemon=" + Thread.currentThread().isDaemon()).join();
        System.out.println(worker);
        pool.shutdown();
        System.out.println(pool.awaitTermination(1, TimeUnit.SECONDS));
    }

    static void failures() throws Exception {
        CompletableFuture<Integer> broken = CompletableFuture.supplyAsync(() -> {
            throw new IllegalStateException("boom");
        });
        try {
            broken.join();
        } catch (CompletionException e) {
            System.out.println("join: " + e.getMessage());
        }
        try {
            broken.get();
        } catch (ExecutionException e) {
            System.out.println("get: " + e.getCause());
        }
        System.out.println(status(broken) + " " + broken.isCompletedExceptionally() + " " + broken.state() + " " + broken.exceptionNow().getMessage());

        System.out.println(broken.exceptionally(thrown -> -1).join()
                + " " + broken.handle((value, thrown) -> thrown.getCause().getMessage()).join()
                + " " + broken.thenApply(value -> value + 1).exceptionally(thrown -> thrown.getClass().getSimpleName().length()).join());

        CompletableFuture<String> direct = new CompletableFuture<>();
        direct.completeExceptionally(new IllegalArgumentException("direct"));
        direct.exceptionally(thrown -> {
            System.out.println("direct sees " + thrown);
            return "";
        }).join();
        direct.thenApply(value -> value).exceptionally(thrown -> {
            System.out.println("downstream sees " + thrown);
            return "";
        }).join();

        CompletableFuture<String> recovered = CompletableFuture.<String>failedFuture(new RuntimeException("first try"))
                .exceptionallyCompose(thrown -> CompletableFuture.supplyAsync(() -> "second try"));
        System.out.println(recovered.join());

        CompletableFuture<String> watched = CompletableFuture.<String>failedFuture(new RuntimeException("source"))
                .whenComplete((value, thrown) -> {
                    throw new IllegalStateException("watcher");
                });
        try {
            watched.join();
        } catch (CompletionException e) {
            System.out.println(e.getCause().getMessage() + " suppressed " + e.getCause().getSuppressed()[0].getMessage());
        }
        try {
            CompletableFuture.completedFuture("ok").whenComplete((value, thrown) -> {
                throw new IllegalStateException("watcher failed " + value);
            }).join();
        } catch (CompletionException e) {
            System.out.println(e.getCause().getMessage());
        }

        CompletableFuture<Integer> pending = new CompletableFuture<>();
        try {
            pending.resultNow();
        } catch (IllegalStateException e) {
            System.out.println("not done yet");
        }
        System.out.println(pending.cancel(true) + " " + pending.isCancelled() + " " + pending.isCompletedExceptionally() + " " + pending.state() + " " + pending.complete(5));
        try {
            pending.join();
        } catch (CancellationException e) {
            System.out.println("cancelled " + e.getMessage());
        }
        try {
            pending.get();
        } catch (CancellationException e) {
            System.out.println("cancelled " + e.getMessage());
        }
        System.out.println(pending.thenApply(value -> value).isCancelled() + " " + pending.thenApply(value -> value).isCompletedExceptionally());

        try {
            CompletableFuture.failedFuture(new java.io.IOException("disk")).get();
        } catch (ExecutionException e) {
            System.out.println(e.getMessage());
        }
    }

    static void combinators() throws Exception {
        try {
            CompletableFuture.allOf(CompletableFuture.completedFuture(1), CompletableFuture.failedFuture(new RuntimeException("second")), CompletableFuture.failedFuture(new RuntimeException("third"))).join();
        } catch (CompletionException e) {
            System.out.println("allOf " + e.getCause().getMessage());
        }
        try {
            CompletableFuture.anyOf(CompletableFuture.failedFuture(new RuntimeException("first")), new CompletableFuture<>()).join();
        } catch (CompletionException e) {
            System.out.println("anyOf " + e.getCause().getMessage());
        }
        System.out.println(CompletableFuture.allOf().isDone() + " " + CompletableFuture.anyOf().isDone());

        CompletableFuture<String> once = new CompletableFuture<>();
        System.out.println(once.getNow("absent") + " " + once.complete("one") + " " + once.complete("two") + " " + once.getNow("absent") + " " + once.resultNow());
        once.obtrudeValue("forced");
        System.out.println(once.join() + " " + status(once));

        CompletionStage<Integer> stage = CompletableFuture.completedStage(5);
        System.out.println(stage.thenApply(value -> value * 2).toCompletableFuture().join() + " " + CompletableFuture.completedFuture(4).copy().join());
        System.out.println(CompletableFuture.runAsync(() -> {}).join() + " " + new CompletableFuture<String>().completeAsync(() -> "async").join());
    }

    static void timing() throws Exception {
        try {
            new CompletableFuture<String>().orTimeout(10, TimeUnit.MILLISECONDS).join();
        } catch (CompletionException e) {
            System.out.println("timed out " + (e.getCause() instanceof TimeoutException));
        }
        System.out.println(new CompletableFuture<String>().completeOnTimeout("fallback", 10, TimeUnit.MILLISECONDS).join());
        System.out.println(CompletableFuture.completedFuture("early").completeOnTimeout("fallback", 10, TimeUnit.MILLISECONDS).join());
        try {
            new CompletableFuture<String>().get(10, TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            System.out.println("get timed out");
        }
        long start = System.nanoTime();
        String delayed = CompletableFuture.supplyAsync(() -> "delayed", CompletableFuture.delayedExecutor(30, TimeUnit.MILLISECONDS)).join();
        System.out.println(delayed + " " + ((System.nanoTime() - start) >= 25_000_000L));
    }

    static void ordering() {
        CompletableFuture<String> source = new CompletableFuture<>();
        StringBuilder order = new StringBuilder();
        source.thenRun(() -> order.append("a"));
        source.thenRun(() -> order.append("b"));
        source.thenApply(value -> order.append("c")).thenRun(() -> order.append("d"));
        System.out.println(status(source) + " " + source.getNumberOfDependents());
        source.complete("go");
        System.out.println(order + " " + status(source));

        CompletableFuture<Integer> first = new CompletableFuture<>();
        CompletableFuture<Integer> last = first;
        for (int i = 0; i < 50_000; i++) last = last.thenApply(value -> value + 1);
        first.complete(0);
        System.out.println("chain " + last.join());

        CompletableFuture<String> outer = new CompletableFuture<>();
        CompletableFuture<String> inner = new CompletableFuture<>();
        StringBuilder steps = new StringBuilder();
        inner.thenRun(() -> steps.append("inner dependent, "));
        outer.thenRun(() -> {
            inner.complete("x");
            steps.append("after complete");
        });
        outer.complete("y");
        System.out.println(steps);
    }
}
