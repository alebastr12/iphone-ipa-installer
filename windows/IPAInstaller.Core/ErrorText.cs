namespace IPAInstaller.Core;

public static class ErrorText
{
    public static string LoginMessage(string raw)
    {
        var text = raw.ToLowerInvariant();
        if (text.Contains("2fa") || text.Contains("auth code") || text.Contains("verification code"))
            return "Неверный или просроченный код 2FA. Попробуйте ещё раз.";
        if (text.Contains("expired"))
            return "Время входа истекло — начните вход заново.";
        if (text.Contains("credential") || text.Contains("password") || text.Contains("incorrect"))
            return "Неверный Apple ID или пароль.";
        var trimmed = raw.Trim();
        return trimmed.Length == 0 ? "Не удалось войти. Попробуйте ещё раз." : $"Не удалось войти: {trimmed}";
    }

    public static string DownloadMessage(string raw, string appName)
    {
        var text = raw.ToLowerInvariant();
        if (text.Contains("license"))
            return $"Приложение «{appName}» не числится в покупках этого Apple ID.";
        var trimmed = raw.Trim();
        return $"Не удалось скачать «{appName}»: {(trimmed.Length == 0 ? "неизвестная ошибка" : trimmed)}";
    }

    public static bool IsConnectionFailure(string raw)
    {
        var text = raw.ToLowerInvariant();
        return text.Contains("could not connect") || text.Contains("cannot connect") || text.Contains("lockdownd")
            || text.Contains("usbmuxd") || text.Contains("mux error") || text.Contains("not connected") || text.Contains("disconnect")
            || text.Contains("connection reset") || text.Contains("connection refused") || text.Contains("broken pipe")
            || text.Contains("could not communicate");
    }

    public static string InstallMessage(string raw, bool network = false)
    {
        var text = raw.ToLowerInvariant();
        if (text.Contains("verification") || text.Contains("verify") || text.Contains("sinf")
            || text.Contains("applicationverificationfailed") || text.Contains("0xe8008015") || text.Contains("signature"))
        {
            return "Не удалось установить: возможно, устройство вошло в другой Apple ID или IPA повреждён. Проверьте, что на устройстве выполнен вход под тем же Apple ID, и повторите.";
        }
        if (text.Contains("locked") || text.Contains("passcode") || text.Contains("password required"))
            return "Устройство заблокировано — разблокируйте его и повторите установку.";
        if (IsConnectionFailure(raw))
        {
            if (network)
                return "Не удалось подключиться к устройству по Wi-Fi. Проверьте, что устройство в той же сети Wi-Fi и включена синхронизация по Wi-Fi (Finder/Apple Devices → устройство → «Показывать в Wi-Fi»), либо подключите кабель.";
            return "Устройство отключено или связь с ним потеряна. Подключите кабель, разблокируйте устройство и повторите.";
        }
        if (text.Contains("no device") || text.Contains("not found") || text.Contains("device not found"))
            return "Устройство не найдено. Подключите кабель, разблокируйте устройство и нажмите «Доверять».";
        if (text.Contains("space") || text.Contains("storage"))
            return "На устройстве недостаточно свободного места.";
        if (text.Contains("trust") || text.Contains("pair") || text.Contains("denied"))
            return "Устройство не доверяет этому компьютеру: разблокируйте его и нажмите «Доверять».";
        if (text.Contains("driver") || text.Contains("amds") || text.Contains("apple mobile device"))
            return "Не найдена служба Apple Mobile Device Service. Установите iTunes или «Apple Devices» из Microsoft Store и повторите.";
        return "Не удалось установить приложение. Подробности — в логе.";
    }

    public static string InstalledListMessage(string raw, bool network = false)
    {
        var text = raw.ToLowerInvariant();
        if (network && (text.Contains("mux") || text.Contains("lockdownd") || text.Contains("could not connect")))
            return "Не удалось получить список приложений по Wi-Fi. Проверьте синхронизацию по Wi-Fi или подключите кабель.";
        if (text.Contains("no device") || text.Contains("not found"))
            return "Устройство не найдено. Подключите кабель, разблокируйте устройство и нажмите «Доверять».";
        if (text.Contains("locked") || text.Contains("passcode"))
            return "Устройство заблокировано — разблокируйте его и повторите.";
        return "Не удалось получить список приложений на устройстве.";
    }

    public static string LogoutMessage(string raw)
    {
        var trimmed = raw.Trim();
        return trimmed.Length == 0 ? "Не удалось выйти из аккаунта." : $"Не удалось выйти из аккаунта: {trimmed}";
    }

    public static string PurchasesMessage(string raw)
    {
        var text = raw.ToLowerInvariant();
        if (text.Contains("unauthorized") || text.Contains("sign in") || text.Contains("authenticated")
            || text.Contains("keyring") || text.Contains("password token") || text.Contains("session"))
            return "Сессия истекла — войдите в Apple ID заново.";
        var trimmed = raw.Trim();
        return trimmed.Length == 0
            ? "Не удалось обновить список покупок."
            : $"Не удалось обновить список покупок: {trimmed}";
    }
}
