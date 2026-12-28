package io.glom.sdk;

import java.io.IOException;

public final class GlomException extends IOException {
    public final String code;
    public final int status;

    public GlomException(String code, int status) {
        super(code);
        this.code = code;
        this.status = status;
    }
}
