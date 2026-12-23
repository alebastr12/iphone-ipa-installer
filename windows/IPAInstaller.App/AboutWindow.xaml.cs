using System.Windows;
using IPAInstaller.Core;

namespace IPAInstaller.App;

public partial class AboutWindow : Window
{
    public AboutWindow(string version, string diagnostics)
    {
        InitializeComponent();
        HeaderText.Text = $"{Strings.AppName} {version}";
        DiagnosticsBox.Text = diagnostics;
    }

    private void CopyButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            Clipboard.SetText(DiagnosticsBox.Text);
            CopiedText.Visibility = Visibility.Visible;
        }
        catch
        {
            // буфер обмена может быть занят другим приложением
        }
    }

    private void CloseButton_Click(object sender, RoutedEventArgs e) => Close();
}
