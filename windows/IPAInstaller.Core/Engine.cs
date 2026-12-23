using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;

namespace IPAInstaller.Core;

public sealed class EngineException : Exception
{
    public EngineException(string message) : base(message) { }
}

public interface IEngineClient
{
    Task<EngineStatus> StatusAsync(CancellationToken ct = default);
    Task<LoginResponse> LoginAsync(string email, string password, string? authCode, string? loginAttemptId, CancellationToken ct = default);
    Task RevokeAsync(string accountId, CancellationToken ct = default);
    Task<PurchasesResponse> PurchasesAsync(string accountId, bool refresh, CancellationToken ct = default);
    Task<string> StartDownloadAsync(string accountId, long appId, string? bundleId, string appName, string outputDirectory, CancellationToken ct = default);
    Task<DownloadJobDto> DownloadStatusAsync(string jobId, CancellationToken ct = default);
    Task CancelDownloadAsync(string jobId, CancellationToken ct = default);
    Task<List<DeviceInfo>> DevicesAsync(CancellationToken ct = default);
}

public sealed class EngineClient : IEngineClient, IDisposable
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true,
    };

    private readonly string _baseUrl;
    private readonly HttpClient _http;
    private readonly bool _ownsHttp;

    public EngineClient(string baseUrl, HttpClient? httpClient = null)
    {
        _baseUrl = baseUrl.TrimEnd('/');
        if (httpClient != null)
        {
            _http = httpClient;
            _ownsHttp = false;
        }
        else
        {
            _http = new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
            _ownsHttp = true;
        }
    }

    public void Dispose()
    {
        if (_ownsHttp) _http.Dispose();
    }

    public async Task<EngineStatus> StatusAsync(CancellationToken ct = default)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, BuildUri("api/status", null));
        var data = await SendAsync(request, TimeSpan.FromSeconds(30), ct).ConfigureAwait(false);
        return Decode<EngineStatus>(data);
    }

    public async Task<LoginResponse> LoginAsync(string email, string password, string? authCode, string? loginAttemptId, CancellationToken ct = default)
    {
        var body = new Dictionary<string, object?>();
        if (!string.IsNullOrEmpty(email)) body["email"] = email;
        if (!string.IsNullOrEmpty(password)) body["password"] = password;
        if (!string.IsNullOrEmpty(authCode)) body["authCode"] = authCode;
        if (!string.IsNullOrEmpty(loginAttemptId)) body["loginAttemptId"] = loginAttemptId;
        using var request = new HttpRequestMessage(HttpMethod.Post, BuildUri("api/auth/login", null))
        {
            Content = JsonContent(body),
        };
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(TimeSpan.FromSeconds(120));
        HttpResponseMessage response;
        try
        {
            response = await _http.SendAsync(request, HttpCompletionOption.ResponseContentRead, cts.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new EngineException("Движок не ответил вовремя");
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw new OperationCanceledException(ct);
        }
        catch (Exception ex)
        {
            throw new EngineException(ex.Message);
        }
        using (response)
        {
            var data = await response.Content.ReadAsByteArrayAsync(cts.Token).ConfigureAwait(false);
            if ((int)response.StatusCode >= 400)
                throw new EngineException(ErrorMessage(data) ?? "Не удалось войти");
            return Decode<LoginResponse>(data);
        }
    }

    public async Task RevokeAsync(string accountId, CancellationToken ct = default)
    {
        var query = $"accountId={Uri.EscapeDataString(accountId)}";
        using var request = new HttpRequestMessage(HttpMethod.Post, BuildUri("api/auth/revoke", query));
        await SendAsync(request, TimeSpan.FromSeconds(30), ct).ConfigureAwait(false);
    }

    public async Task<PurchasesResponse> PurchasesAsync(string accountId, bool refresh, CancellationToken ct = default)
    {
        var query = $"accountId={Uri.EscapeDataString(accountId)}" + (refresh ? "&refresh=1" : "");
        using var request = new HttpRequestMessage(HttpMethod.Get, BuildUri("api/purchases", query));
        var data = await SendAsync(request, TimeSpan.FromSeconds(180), ct).ConfigureAwait(false);
        try
        {
            using var doc = JsonDocument.Parse(data);
            var root = doc.RootElement;
            bool? success = root.TryGetProperty("success", out var s) && (s.ValueKind == JsonValueKind.True || s.ValueKind == JsonValueKind.False) ? s.GetBoolean() : null;
            string? message = root.TryGetProperty("message", out var m) && m.ValueKind == JsonValueKind.String ? m.GetString() : null;
            if (success == false)
                throw new EngineException(message ?? ErrorMessage(data) ?? "Не удалось получить список покупок");
            var result = JsonSerializer.Deserialize<PurchasesResponse>(data, JsonOptions) ?? new PurchasesResponse { Success = true };
            result.Items ??= new List<PurchaseItem>();
            return result;
        }
        catch (EngineException)
        {
            throw;
        }
        catch (JsonException)
        {
            throw new EngineException("Не удалось разобрать ответ движка");
        }
    }

    public async Task<string> StartDownloadAsync(string accountId, long appId, string? bundleId, string appName, string outputDirectory, CancellationToken ct = default)
    {
        Directory.CreateDirectory(outputDirectory);
        var body = new Dictionary<string, object?>
        {
            ["accountId"] = accountId,
            ["appId"] = appId,
            ["appName"] = appName,
            ["platform"] = "iphone",
            ["outputPath"] = outputDirectory,
        };
        if (!string.IsNullOrEmpty(bundleId)) body["bundleId"] = bundleId;
        using var request = new HttpRequestMessage(HttpMethod.Post, BuildUri("api/download", null))
        {
            Content = JsonContent(body),
        };
        var data = await SendAsync(request, TimeSpan.FromSeconds(30), ct).ConfigureAwait(false);
        try
        {
            using var doc = JsonDocument.Parse(data);
            var root = doc.RootElement;
            if (root.TryGetProperty("success", out var success) && success.ValueKind == JsonValueKind.False)
                throw new EngineException(ErrorMessage(data) ?? "Не удалось начать скачивание");
            if (!root.TryGetProperty("jobId", out var jobId) || jobId.ValueKind != JsonValueKind.String || string.IsNullOrEmpty(jobId.GetString()))
                throw new EngineException("Движок не вернул идентификатор задачи скачивания");
            return jobId.GetString()!;
        }
        catch (EngineException)
        {
            throw;
        }
        catch (JsonException)
        {
            throw new EngineException("Не удалось разобрать ответ движка");
        }
    }

    public async Task<DownloadJobDto> DownloadStatusAsync(string jobId, CancellationToken ct = default)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, BuildUri("api/download/status", $"jobId={Uri.EscapeDataString(jobId)}"));
        var data = await SendAsync(request, TimeSpan.FromSeconds(30), ct).ConfigureAwait(false);
        return Decode<DownloadJobDto>(data);
    }

    public async Task CancelDownloadAsync(string jobId, CancellationToken ct = default)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, BuildUri("api/queue/cancel", null))
        {
            Content = JsonContent(new Dictionary<string, object?> { ["jobId"] = jobId }),
        };
        await SendAsync(request, TimeSpan.FromSeconds(15), ct).ConfigureAwait(false);
    }

    public async Task<List<DeviceInfo>> DevicesAsync(CancellationToken ct = default)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, BuildUri("api/install/devices", null));
        var data = await SendAsync(request, TimeSpan.FromSeconds(20), ct).ConfigureAwait(false);
        try
        {
            using var doc = JsonDocument.Parse(data);
            if (!doc.RootElement.TryGetProperty("devices", out var devicesElement) || devicesElement.ValueKind != JsonValueKind.Array)
                return new List<DeviceInfo>();
            return devicesElement.Deserialize<List<DeviceInfo>>(JsonOptions) ?? new List<DeviceInfo>();
        }
        catch (JsonException)
        {
            throw new EngineException("Не удалось разобрать ответ движка");
        }
    }

    private Uri BuildUri(string path, string? query)
    {
        var uri = $"{_baseUrl}/{path}";
        if (!string.IsNullOrEmpty(query)) uri += "?" + query;
        return new Uri(uri);
    }

    private static StringContent JsonContent(object body)
    {
        var json = JsonSerializer.Serialize(body);
        return new StringContent(json, Encoding.UTF8, "application/json");
    }

    private async Task<byte[]> SendAsync(HttpRequestMessage request, TimeSpan timeout, CancellationToken ct)
    {
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(timeout);
        HttpResponseMessage response;
        try
        {
            response = await _http.SendAsync(request, HttpCompletionOption.ResponseContentRead, cts.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw new OperationCanceledException(ct);
        }
        catch (OperationCanceledException)
        {
            throw new EngineException("Движок не отвечает");
        }
        catch (Exception ex)
        {
            throw new EngineException(ex.Message);
        }
        using (response)
        {
            var data = await response.Content.ReadAsByteArrayAsync(CancellationToken.None).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
                throw new EngineException(ErrorMessage(data) ?? $"Ошибка движка (HTTP {(int)response.StatusCode})");
            return data;
        }
    }

    private static T Decode<T>(byte[] data)
    {
        try
        {
            return JsonSerializer.Deserialize<T>(data, JsonOptions)
                   ?? throw new EngineException("Не удалось разобрать ответ движка");
        }
        catch (JsonException)
        {
            throw new EngineException("Не удалось разобрать ответ движка");
        }
    }

    private static string? ErrorMessage(byte[] data)
    {
        try
        {
            using var doc = JsonDocument.Parse(data);
            if (doc.RootElement.ValueKind == JsonValueKind.Object)
            {
                if (doc.RootElement.TryGetProperty("message", out var message) && message.ValueKind == JsonValueKind.String)
                {
                    var text = message.GetString();
                    if (!string.IsNullOrWhiteSpace(text)) return text;
                }
                if (doc.RootElement.TryGetProperty("error", out var error) && error.ValueKind == JsonValueKind.String)
                {
                    var text = error.GetString();
                    if (!string.IsNullOrWhiteSpace(text)) return text;
                }
            }
        }
        catch (JsonException) { }
        var raw = Encoding.UTF8.GetString(data).Trim();
        return raw.Length == 0 ? null : raw[..Math.Min(raw.Length, 300)];
    }
}

public sealed class EngineServer
{
    private readonly string _helpersDirectory;
    private readonly object _lock = new();
    private readonly StringBuilder _output = new();
    private Process? _process;
    private HttpClient? _probeClient;
    private string? _baseUrl;

    public EngineServer(string helpersDirectory)
    {
        _helpersDirectory = helpersDirectory;
    }

    public string EnginePath =>
        Path.Combine(_helpersDirectory, OperatingSystem.IsWindows() ? "ipatool.exe" : "ipatool");

    public static string[] LaunchArguments(int port) =>
        new[] { "gui", "--no-browser", "--host", "127.0.0.1", "--port", port.ToString() };

    public static Uri ReadinessProbeUri(string baseUrl) => new(baseUrl.TrimEnd('/') + "/");

    public static int FreePort()
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        return port;
    }

    public async Task<string> StartAsync()
    {
        var enginePath = EnginePath;
        if (!File.Exists(enginePath))
            throw new EngineException($"Движок не найден: {enginePath}. Переустановите приложение.");
        TerminateStaleEngines();
        Exception? lastError = null;
        for (var attempt = 1; attempt <= 2; attempt++)
        {
            try
            {
                return await StartOnceAsync(enginePath).ConfigureAwait(false);
            }
            catch (Exception ex)
            {
                lastError = ex;
                Stop();
                if (attempt < 2)
                    await Task.Delay(300).ConfigureAwait(false);
            }
        }
        throw lastError ?? new EngineException("Движок не запустился");
    }

    private async Task<string> StartOnceAsync(string enginePath)
    {
        var port = FreePort();
        var psi = new ProcessStartInfo
        {
            FileName = enginePath,
            WorkingDirectory = _helpersDirectory,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        foreach (var arg in LaunchArguments(port)) psi.ArgumentList.Add(arg);

        var process = new Process { StartInfo = psi };
        process.OutputDataReceived += (_, e) => AppendOutput(e.Data);
        process.ErrorDataReceived += (_, e) => AppendOutput(e.Data);

        lock (_lock)
        {
            _output.Clear();
            _process = process;
            _baseUrl = null;
        }
        try
        {
            if (!process.Start())
                throw new EngineException("Не удалось запустить движок");
        }
        catch (Exception ex) when (ex is not EngineException)
        {
            throw new EngineException($"Не удалось запустить движок: {ex.Message}");
        }
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();

        var baseUrl = $"http://127.0.0.1:{port}";
        _probeClient ??= new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
        var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(20);
        while (DateTime.UtcNow < deadline)
        {
            bool exited;
            try { exited = process.HasExited; } catch { exited = false; }
            if (exited)
            {
                var tail = OutputTail();
                Stop();
                throw new EngineException($"Движок завершился при запуске: {tail}");
            }
            if (await ProbeAsync(baseUrl).ConfigureAwait(false))
            {
                lock (_lock) _baseUrl = baseUrl;
                return baseUrl;
            }
            await Task.Delay(150).ConfigureAwait(false);
        }
        var timeoutTail = OutputTail();
        Stop();
        throw new EngineException($"Движок не запустился за 20 секунд: {timeoutTail}");
    }

    private async Task<bool> ProbeAsync(string baseUrl)
    {
        try
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(1));
            using var response = await _probeClient!.GetAsync(ReadinessProbeUri(baseUrl), cts.Token).ConfigureAwait(false);
            return response.StatusCode == HttpStatusCode.OK;
        }
        catch
        {
            return false;
        }
    }

    public void Stop()
    {
        Process? process;
        lock (_lock)
        {
            process = _process;
            _process = null;
            _baseUrl = null;
        }
        if (process == null) return;
        try
        {
            if (!process.HasExited)
            {
                process.Kill(entireProcessTree: true);
                process.WaitForExit(2000);
            }
        }
        catch
        {
            // процесс уже завершился
        }
        finally
        {
            process.Dispose();
        }
    }

    public void Dispose()
    {
        Stop();
        _probeClient?.Dispose();
        _probeClient = null;
    }

    private void TerminateStaleEngines()
    {
        var enginePath = Path.GetFullPath(EnginePath);
        var ownPid = Environment.ProcessId;
        var processes = new List<Process>();
        foreach (var candidate in Process.GetProcessesByName("ipatool"))
        {
            try
            {
                if (candidate.Id == ownPid) { candidate.Dispose(); continue; }
                var modulePath = candidate.MainModule?.FileName;
                if (!string.IsNullOrEmpty(modulePath) &&
                    string.Equals(Path.GetFullPath(modulePath), enginePath, StringComparison.OrdinalIgnoreCase))
                {
                    processes.Add(candidate);
                }
                else
                {
                    candidate.Dispose();
                }
            }
            catch
            {
                candidate.Dispose();
            }
        }
        if (processes.Count == 0) return;
        foreach (var proc in processes)
        {
            try
            {
                if (!proc.HasExited) proc.Kill(entireProcessTree: true);
            }
            catch { }
        }
        var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(2);
        while (DateTime.UtcNow < deadline)
        {
            if (processes.All(p => { try { return p.HasExited; } catch { return true; } })) break;
            Thread.Sleep(50);
        }
        foreach (var proc in processes)
        {
            try
            {
                if (!proc.HasExited) proc.Kill(entireProcessTree: true);
            }
            catch { }
            proc.Dispose();
        }
    }

    private void AppendOutput(string? line)
    {
        if (line == null) return;
        lock (_lock)
        {
            if (_output.Length > 64 * 1024)
                _output.Remove(0, _output.Length - 32 * 1024);
            _output.AppendLine(line);
        }
    }

    private string OutputTail()
    {
        lock (_lock)
        {
            var text = _output.ToString().Trim();
            return text.Length <= 2000 ? text : text[^2000..];
        }
    }
}
