import java.util.logging.*;

public class Defaults {
    static class Worker {
        private static final Logger LOG = Logger.getLogger(Worker.class.getName());

        void run() {
            LOG.info("working");
            LOG.log(Level.WARNING, "slow: {0} ms for {1}", new Object[] { 1234, "job" });
            LOG.fine("not shown");
        }
    }

    public static void main(String[] args) {
        Logger log = Logger.getLogger("app");
        log.info("hello");
        log.severe(() -> "from a supplier");
        new Worker().run();
        Runnable lambda = () -> log.warning("inside a lambda");
        lambda.run();
        log.log(Level.SEVERE, "failed", new IllegalStateException("boom", new RuntimeException("root")));
        log.logp(Level.INFO, "Explicit", "method", "with an explicit source");
        Logger.getLogger("").info("root");
        Logger.getAnonymousLogger().info("anonymous");
    }
}
