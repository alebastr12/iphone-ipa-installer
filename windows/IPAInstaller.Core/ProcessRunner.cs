using System.Diagnostics;
using System.Text;

namespace IPAInstaller.Core;

public sealed record ProcessResult(int ExitCode, string Stdout, string Stderr);

public sealed class ProcessRunException : Exception
{
    public bool TimedOut { get; }

    public ProcessRunException(string message, bool timedOut = false, Exception? inner = null)
        : base(message, inner)
    {
        TimedOut = timedOut;
    }
}

public interface IProcessRunner
{
    Task<ProcessResult> RunAsync(
        string executable,
        IReadOnlyList<string> arguments,
        TimeSpan? timeout = null,
        IReadOnlyDictionary<string, string>? environment = null,
        Action<string>? onLine = null,
        CancellationToken ct = default);
}

public sealed class ProcessRunner : IProcessRunner
{
    private readonly int _maxCapturedBytes;

    public ProcessRunner(int maxCapturedBytes = 512 * 1024)
    {
        _maxCapturedBytes = maxCapturedBytes;
    }

    public async Task<ProcessResult> RunAsync(
        string executable,
        IReadOnlyList<string> arguments,
        TimeSpan? timeout = null,
        IReadOnlyDictionary<string, string>? environment = null,
        Action<string>? onLine = null,
        CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        var psi = new ProcessStartInfo
        {
            FileName = executable,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        foreach (var arg in arguments) psi.ArgumentList.Add(arg);
        if (environment != null)
        {
            foreach (var pair in environment) psi.Environment[pair.Key] = pair.Value;
        }

        using var process = new Process { StartInfo = psi };
        var stdout = new StringBuilder();
        var stderr = new StringBuilder();
        var stdoutDone = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var stderrDone = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var emitLock = new object();
        var capturedLock = new object();

        void Append(StringBuilder target, string text)
        {
            lock (capturedLock)
            {
                if (target.Length >= _maxCapturedBytes) return;
                var remaining = _maxCapturedBytes - target.Length;
                if (text.Length > remaining) text = text[..remaining];
                target.AppendLine(text);
            }
        }

        process.OutputDataReceived += (_, e) =>
        {
            if (e.Data == null)
            {
                stdoutDone.TrySetResult();
                return;
            }
            Append(stdout, e.Data);
            if (onLine != null) lock (emitLock) onLine(e.Data);
        };
        process.ErrorDataReceived += (_, e) =>
        {
            if (e.Data == null)
            {
                stderrDone.TrySetResult();
                return;
            }
            Append(stderr, e.Data);
            if (onLine != null) lock (emitLock) onLine(e.Data);
        };

        try
        {
            if (!process.Start())
                throw new ProcessRunException("Не удалось запустить процесс");
        }
        catch (Exception ex) when (ex is not ProcessRunException)
        {
            throw new ProcessRunException(ex.Message, false, ex);
        }

        process.BeginOutputReadLine();
        process.BeginErrorReadLine();

        using var registration = ct.Register(() => TryKill(process));
        var waitTask = process.WaitForExitAsync(CancellationToken.None);
        var timedOut = false;
        if (timeout.HasValue)
        {
            var delayTask = Task.Delay(timeout.Value, CancellationToken.None);
            var completed = await Task.WhenAny(waitTask, delayTask);
            if (completed != waitTask)
            {
                timedOut = true;
                TryKill(process);
                try { await waitTask.WaitAsync(TimeSpan.FromSeconds(2)); } catch { }
                throw new ProcessRunException($"Превышено время ожидания ({timeout.Value.TotalSeconds:0} с)", true);
            }
        }
        else
        {
            await waitTask;
        }

        if (ct.IsCancellationRequested)
        {
            TryKill(process);
            throw new OperationCanceledException(ct);
        }

        try { await Task.WhenAll(stdoutDone.Task, stderrDone.Task).WaitAsync(TimeSpan.FromSeconds(2)); }
        catch (TimeoutException) { }

        if (timedOut) throw new ProcessRunException("Превышено время ожидания", true);
        return new ProcessResult(process.ExitCode, stdout.ToString(), stderr.ToString());
    }

    private static void TryKill(Process process)
    {
        try
        {
            if (!process.HasExited) process.Kill(entireProcessTree: true);
        }
        catch
        {
            // процесс уже завершился
        }
    }
}
