package io.pingvela.sdk;

import java.io.IOException;

public final class PingVelaException extends IOException {
    public final String code;
    public final int status;

    public PingVelaException(String code, int status) {
        super(code);
        this.code = code;
        this.status = status;
    }
}
