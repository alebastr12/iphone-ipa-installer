using System.Windows;

namespace IPAInstaller.App;

public partial class LogWindow : Window
{
    public LogWindow(string title, string text)
    {
        InitializeComponent();
        Title = title;
        LogBox.Text = text;
    }

    private void CloseButton_Click(object sender, RoutedEventArgs e) => Close();
}
