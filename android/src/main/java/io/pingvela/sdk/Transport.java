package io.pingvela.sdk;

import java.io.IOException;
import java.util.Map;

/** Accepts a path relative to /v1/ and returns the decoded data value. */
public interface Transport {
    Object request(String path, Map<String, Object> input) throws IOException;
}
