using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace PingVela;

internal sealed class HttpTransport : IDisposable
{
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping
    };

    private readonly HttpClient client;
    private readonly AuthenticationHeaderValue authorization;
    private readonly string baseUrl;
    private readonly int timeoutMs;

    internal HttpTransport(string baseUrl, string token, int timeoutMs, HttpMessageHandler? handler)
    {
        if (!Uri.TryCreate(baseUrl, UriKind.Absolute, out var uri)
            || (uri.Scheme != "https"
                && !(uri.Scheme == "http" && uri.Host is ("127.0.0.1" or "localhost" or "[::1]")))
            || string.IsNullOrEmpty(uri.Host) || !string.IsNullOrEmpty(uri.UserInfo)
            || !string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment)
            || string.IsNullOrWhiteSpace(token) || token.Any(char.IsControl) || timeoutMs <= 0)
            throw new PingVelaException("INVALID_CONFIG");

        this.baseUrl = uri.AbsoluteUri.TrimEnd('/');
        this.timeoutMs = timeoutMs;
        authorization = new AuthenticationHeaderValue("Bearer", token);
        client = handler is null
            ? new HttpClient(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
            : new HttpClient(handler, disposeHandler: false);
        client.Timeout = Timeout.InfiniteTimeSpan;
    }

    internal async Task<T> RequestAsync<T>(string route, object input, CancellationToken cancellationToken)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, $"{baseUrl}/v1/{route}")
        {
            Content = JsonContent.Create(input, options: JsonOptions)
        };
        request.Headers.Authorization = authorization;
        using var timeout = new CancellationTokenSource(timeoutMs);
        using var signal = CancellationTokenSource.CreateLinkedTokenSource(timeout.Token, cancellationToken);
        try
        {
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, signal.Token)
                .ConfigureAwait(false);
            int status = (int)response.StatusCode;
            if (status is 301 or 302 or 303 or 307 or 308)
                throw new PingVelaException("NETWORK_ERROR");
            try
            {
                using var stream = await response.Content.ReadAsStreamAsync(signal.Token).ConfigureAwait(false);
                using var json = await JsonDocument.ParseAsync(stream, cancellationToken: signal.Token).ConfigureAwait(false);
                var envelope = json.RootElement;
                if (!response.IsSuccessStatusCode)
                {
                    if (TryProperty(envelope, "error", out var error) && error.ValueKind == JsonValueKind.String)
                        throw new PingVelaException(error.GetString()!, status);
                    throw new PingVelaException("HTTP_ERROR", status);
                }
                if (!TryProperty(envelope, "data", out var data) || data.ValueKind is JsonValueKind.Null)
                    throw new PingVelaException("INVALID_RESPONSE", status);

                var value = data.Deserialize<T>(JsonOptions);
                if (value is null || value is NoteResult { Note: null } or MediaResult { Base64: null } or Acknowledgement { Ok: false }
                    || value is Account && (!TryProperty(data, "id", out var id) || id.ValueKind != JsonValueKind.String
                        || !TryProperty(data, "source", out var source) || source.ValueKind != JsonValueKind.String))
                    throw new PingVelaException("INVALID_RESPONSE", status);

                return value;
            }
            catch (JsonException)
            {
                throw new PingVelaException(response.IsSuccessStatusCode ? "INVALID_RESPONSE" : "HTTP_ERROR", status);
            }
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            throw new PingVelaException(timeout.IsCancellationRequested ? "TIMEOUT" : "NETWORK_ERROR");
        }
        catch (Exception error) when (error is HttpRequestException or IOException)
        {
            throw new PingVelaException("NETWORK_ERROR");
        }
    }

    private static bool TryProperty(JsonElement value, string name, out JsonElement property)
    {
        if (value.ValueKind == JsonValueKind.Object)
            return value.TryGetProperty(name, out property);
        property = default;
        return false;
    }

    public void Dispose() => client.Dispose();
}
