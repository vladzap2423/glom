package io.pingvela.sdk;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.SocketTimeoutException;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Map;

public final class HttpTransport implements Transport {
    private final String baseUrl;
    private final String token;
    private final int timeoutMs;

    public HttpTransport(String baseUrl, String token) throws PingVelaException {
        this(baseUrl, token, 30_000);
    }

    public HttpTransport(String baseUrl, String token, int timeoutMs) throws PingVelaException {
        URI url;
        try {
            url = URI.create(baseUrl);
        } catch (IllegalArgumentException | NullPointerException error) {
            throw new PingVelaException("INVALID_CONFIG", 0);
        }
        String host = url.getHost();
        boolean loopback = "localhost".equalsIgnoreCase(host) || "127.0.0.1".equals(host) || "[::1]".equals(host);
        if (host == null || url.getRawUserInfo() != null || url.getRawQuery() != null
                || url.getRawFragment() != null || token == null || token.trim().isEmpty()
                || token.indexOf('\r') >= 0 || token.indexOf('\n') >= 0 || timeoutMs <= 0
                || !("https".equalsIgnoreCase(url.getScheme()) || (loopback && "http".equalsIgnoreCase(url.getScheme())))) {
            throw new PingVelaException("INVALID_CONFIG", 0);
        }
        this.baseUrl = url.toASCIIString().replaceAll("/+$", "");
        this.token = token;
        this.timeoutMs = timeoutMs;
    }

    @Override
    public Object request(String path, Map<String, Object> input) throws IOException {
        if (!path.matches("[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*"))
            throw new PingVelaException("INVALID_CONFIG", 0);
        HttpURLConnection connection = null;
        try {
            connection = (HttpURLConnection) new URL(baseUrl + "/v1/" + path).openConnection();
            connection.setInstanceFollowRedirects(false);
            connection.setConnectTimeout(timeoutMs);
            connection.setReadTimeout(timeoutMs);
            connection.setRequestMethod("POST");
            connection.setRequestProperty("Authorization", "Bearer " + token);
            connection.setRequestProperty("Content-Type", "application/json");
            connection.setDoOutput(true);
            byte[] body = Json.encode(input).getBytes(StandardCharsets.UTF_8);
            connection.setFixedLengthStreamingMode(body.length);
            try (OutputStream output = connection.getOutputStream()) {
                output.write(body);
            }
            int status = connection.getResponseCode();
            boolean success = status >= 200 && status < 300;
            Map<?, ?> envelope = null;
            try (InputStream response = success ? connection.getInputStream() : connection.getErrorStream()) {
                if (response != null) {
                    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                    byte[] buffer = new byte[8192];
                    int count;
                    while ((count = response.read(buffer)) != -1) bytes.write(buffer, 0, count);
                    Object decoded = Json.parse(new String(bytes.toByteArray(), StandardCharsets.UTF_8));
                    if (decoded instanceof Map) envelope = (Map<?, ?>) decoded;
                }
            } catch (IllegalArgumentException ignored) {
                // Invalid JSON is classified by the HTTP status below.
            }
            if (!success) {
                Object error = envelope == null ? null : envelope.get("error");
                throw new PingVelaException(error instanceof String ? (String) error : "HTTP_ERROR", status);
            }
            if (envelope == null || !envelope.containsKey("data"))
                throw new PingVelaException("INVALID_RESPONSE", status);
            return envelope.get("data");
        } catch (PingVelaException error) {
            throw error;
        } catch (SocketTimeoutException error) {
            throw new PingVelaException("TIMEOUT", 0);
        } catch (IOException error) {
            throw new PingVelaException("NETWORK_ERROR", 0);
        } finally {
            if (connection != null) connection.disconnect();
        }
    }
}
