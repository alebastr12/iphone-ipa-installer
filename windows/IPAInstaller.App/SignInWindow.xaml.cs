using System.ComponentModel;
using System.Windows;
using IPAInstaller.Core;

namespace IPAInstaller.App;

public partial class SignInWindow : Window
{
    private readonly IEngineClient _engine;
    private bool _awaitingCode;
    private string? _attemptId;
    private bool _busy;

    public SignInWindow(IEngineClient engine)
    {
        InitializeComponent();
        _engine = engine;
        Loaded += (_, _) => EmailBox.Focus();
    }

    private void ShowError(string message)
    {
        ErrorText.Text = message;
        ErrorText.Visibility = string.IsNullOrEmpty(message) ? Visibility.Collapsed : Visibility.Visible;
    }

    private void SetBusy(bool busy, bool awaitingCode)
    {
        _busy = busy;
        PrimaryButton.IsEnabled = !busy;
        EmailBox.IsEnabled = !busy && !awaitingCode;
        PasswordBox.IsEnabled = !busy && !awaitingCode;
        CodeBox.IsEnabled = !busy;
        if (busy)
        {
            PrimaryButton.Content = Strings.SignInInProgress;
        }
        else
        {
            PrimaryButton.Content = awaitingCode ? Strings.Confirm : Strings.SignInShort;
        }
    }

    private async void PrimaryButton_Click(object sender, RoutedEventArgs e)
    {
        if (_busy) return;
        if (!_awaitingCode)
        {
            var email = EmailBox.Text.Trim();
            var password = PasswordBox.Password;
            if (email.Length == 0 || password.Length == 0)
            {
                ShowError(Strings.SignInEmptyFields);
                return;
            }
            ShowError("");
            SetBusy(true, false);
            try
            {
                var response = await _engine.LoginAsync(email, password, null, null);
                if (response.AuthCodeRequired == true)
                {
                    _awaitingCode = true;
                    _attemptId = response.LoginAttemptId;
                    CodePanel.Visibility = Visibility.Visible;
                    SetBusy(false, true);
                    CodeBox.Focus();
                    return;
                }
                if (response.Success)
                {
                    DialogResult = true;
                    return;
                }
                ShowError(IPAInstaller.Core.ErrorText.LoginMessage(response.Message ?? ""));
            }
            catch (Exception ex)
            {
                ShowError(IPAInstaller.Core.ErrorText.LoginMessage(ex.Message));
            }
            finally
            {
                SetBusy(false, _awaitingCode);
            }
        }
        else
        {
            var code = CodeBox.Text.Trim();
            if (code.Length == 0)
            {
                ShowError(Strings.SignInCodeEmpty);
                return;
            }
            ShowError("");
            SetBusy(true, true);
            try
            {
                var response = await _engine.LoginAsync("", "", code, _attemptId);
                if (response.AuthCodeRequired == true)
                {
                    _attemptId = response.LoginAttemptId ?? _attemptId;
                    ShowError("Неверный или просроченный код 2FA. Попробуйте ещё раз.");
                    return;
                }
                if (response.Success)
                {
                    DialogResult = true;
                    return;
                }
                ShowError(IPAInstaller.Core.ErrorText.LoginMessage(response.Message ?? ""));
            }
            catch (Exception ex)
            {
                ShowError(IPAInstaller.Core.ErrorText.LoginMessage(ex.Message));
            }
            finally
            {
                SetBusy(false, true);
            }
        }
    }

    private void CancelButton_Click(object sender, RoutedEventArgs e)
    {
        DialogResult = false;
    }

    private void Window_Closing(object? sender, CancelEventArgs e)
    {
        PasswordBox.Clear();
        CodeBox.Clear();
    }
}
