package java.util.concurrent;

public enum TimeUnit {
    NANOSECONDS(1L),
    MICROSECONDS(1_000L),
    MILLISECONDS(1_000_000L),
    SECONDS(1_000_000_000L),
    MINUTES(60_000_000_000L),
    HOURS(3_600_000_000_000L),
    DAYS(86_400_000_000_000L);

    private final long scale;

    TimeUnit(long scale) {
        this.scale = scale;
    }

    public long convert(long sourceDuration, TimeUnit sourceUnit) {
        return sourceUnit.scaleTo(sourceDuration, this);
    }

    public long toNanos(long duration) {
        return scaleTo(duration, NANOSECONDS);
    }

    public long toMicros(long duration) {
        return scaleTo(duration, MICROSECONDS);
    }

    public long toMillis(long duration) {
        return scaleTo(duration, MILLISECONDS);
    }

    public long toSeconds(long duration) {
        return scaleTo(duration, SECONDS);
    }

    public long toMinutes(long duration) {
        return scaleTo(duration, MINUTES);
    }

    public long toHours(long duration) {
        return scaleTo(duration, HOURS);
    }

    public long toDays(long duration) {
        return scaleTo(duration, DAYS);
    }

    public void sleep(long timeout) throws InterruptedException {
        if (timeout <= 0) return;
        long nanos = toNanos(timeout);
        Thread.sleep(nanos / 1_000_000L, (int) (nanos % 1_000_000L));
    }

    public void timedJoin(Thread thread, long timeout) throws InterruptedException {
        if (timeout <= 0) return;
        thread.join(Math.max(1L, toMillis(timeout)));
    }

    public void timedWait(Object monitor, long timeout) throws InterruptedException {
        if (timeout <= 0) return;
        long nanos = toNanos(timeout);
        monitor.wait(nanos / 1_000_000L, (int) (nanos % 1_000_000L));
    }

    private long scaleTo(long duration, TimeUnit target) {
        if (target.scale == scale) return duration;
        if (target.scale > scale) return duration / (target.scale / scale);
        long ratio = scale / target.scale;
        long limit = Long.MAX_VALUE / ratio;
        if (duration > limit) return Long.MAX_VALUE;
        if (duration < -limit) return Long.MIN_VALUE;
        return duration * ratio;
    }
}
