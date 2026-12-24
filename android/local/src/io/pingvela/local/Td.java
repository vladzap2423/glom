package io.pingvela.local;

import java.io.IOException;
import java.util.Map;

public interface Td extends AutoCloseable {
    Map<String, Object> call(Map<String, Object> request) throws IOException;
    /** Optional event stream for injected clients. Keep this independent of call's request lock. */
    default Map<String, Object> changes(String since, int waitMs) throws IOException {
        throw new io.pingvela.sdk.PingVelaException("UNSUPPORTED_OPERATION", 0);
    }

    /** Signals a mutation that occurred in the transport without a TDLib request. */
    default void localChange() {}

    @Override void close();
}
