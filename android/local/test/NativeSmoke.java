package io.pingvela.local;
import java.util.Collections;
public final class NativeSmoke {
    public static void main(String[] args) throws Exception {
        try (NativeTd first = new NativeTd(); NativeTd second = new NativeTd()) {
            for (NativeTd client : new NativeTd[]{ first, second, first }) {
                Object state = client.call(Collections.singletonMap("@type", "getAuthorizationState")).get("@type");
                if (!"authorizationStateWaitTdlibParameters".equals(state)) throw new AssertionError(state);
            }
        }
        System.out.println("TDLib JNI: two local clients OK");
    }
}
