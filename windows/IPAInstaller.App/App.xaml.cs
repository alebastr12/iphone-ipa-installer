using System.IO;
using System.Windows;
using System.Windows.Threading;

namespace IPAInstaller.App;

public partial class App : Application
{
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        if (e.Args.Contains("--smoke-test"))
        {
            RunSmokeTest(expectMain: false);
            return;
        }
        if (e.Args.Contains("--smoke-test-main"))
        {
            RunSmokeTest(expectMain: true);
            return;
        }
        var window = new MainWindow();
        MainWindow = window;
        window.Show();
    }

    private void RunSmokeTest(bool expectMain)
    {
        try
        {
            if (!expectMain)
            {
                Environment.SetEnvironmentVariable("IPA_INSTALLER_HELPERS",
                    Path.Combine(Path.GetTempPath(), "ipa-missing-helpers-" + Guid.NewGuid().ToString("N")));
            }
            Environment.SetEnvironmentVariable("IPA_INSTALLER_DATA",
                Path.Combine(Path.GetTempPath(), "ipa-smoke-data-" + Guid.NewGuid().ToString("N")));
            var window = new MainWindow();
            MainWindow = window;
            window.Show();
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(expectMain ? 3500 : 1200) };
            timer.Tick += (_, _) =>
            {
                timer.Stop();
                var ok = expectMain ? window.IsMainContentVisible : window.IsFailureVisible;
                if (!ok)
                {
                    try
                    {
                        File.WriteAllText(Path.Combine(Path.GetTempPath(), "ipa-smoke-error.txt"),
                            $"Smoke test failed: expectMain={expectMain}, main={window.IsMainContentVisible}, failure={window.IsFailureVisible}, failureText={window.FailureMessage}");
                    }
                    catch
                    {
                        // остаётся только код возврата
                    }
                }
                window.Close();
                Shutdown(ok ? 0 : 2);
            };
            timer.Start();
        }
        catch (Exception ex)
        {
            try
            {
                File.WriteAllText(Path.Combine(Path.GetTempPath(), "ipa-smoke-error.txt"), ex.ToString());
            }
            catch
            {
                // ничего не остаётся, кроме кода возврата
            }
            Shutdown(2);
        }
    }
}
