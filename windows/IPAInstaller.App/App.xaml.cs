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
            RunSmokeTest();
            return;
        }
        var window = new MainWindow();
        MainWindow = window;
        window.Show();
    }

    private void RunSmokeTest()
    {
        try
        {
            Environment.SetEnvironmentVariable("IPA_INSTALLER_HELPERS",
                Path.Combine(Path.GetTempPath(), "ipa-missing-helpers-" + Guid.NewGuid().ToString("N")));
            Environment.SetEnvironmentVariable("IPA_INSTALLER_DATA",
                Path.Combine(Path.GetTempPath(), "ipa-smoke-data-" + Guid.NewGuid().ToString("N")));
            var window = new MainWindow();
            MainWindow = window;
            window.Show();
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(1200) };
            timer.Tick += (_, _) =>
            {
                timer.Stop();
                window.Close();
                Shutdown(0);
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
