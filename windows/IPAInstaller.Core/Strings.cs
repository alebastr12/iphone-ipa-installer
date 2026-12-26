using System.Globalization;

namespace IPAInstaller.Core;

public static class Strings
{
    public const string AppName = "IPA Installer";

    public const string StartingEngine = "Запуск движка…";
    public const string EngineFailedTitle = "Движок не запустился";
    public const string Retry = "Повторить";
    public const string NoDevice = "Устройство не подключено";
    public const string ChooseDevice = "Выбрать устройство";
    public const string NoDeviceHint = "Подключите кабелем или по Wi-Fi, разблокируйте и нажмите «Доверять»";
    public const string Refresh = "Обновить";
    public const string SignIn = "Войти в Apple ID";
    public const string SignInShort = "Войти";
    public const string Confirm = "Подтвердить";
    public const string Cancel = "Отмена";
    public const string Close = "Закрыть";
    public const string SignOut = "Выйти";
    public const string RefreshPurchases = "Обновить список покупок";
    public const string AppleIdField = "Apple ID (email)";
    public const string PasswordField = "Пароль";
    public const string CodeField = "Код 2FA (6 цифр)";
    public const string SignInHint = "Код из приложения или СМС";
    public const string SignInEmptyFields = "Введите Apple ID и пароль.";
    public const string SignInCodeEmpty = "Введите код 2FA.";
    public const string SignInEngineNotReady = "Движок ещё не запущен. Подождите пару секунд и попробуйте снова.";
    public const string EngineNotResponding = "Движок не отвечает. Нажмите «Повторить», чтобы перезапустить его.";
    public const string SignInInProgress = "Вход…";
    public const string SearchPlaceholder = "Поиск";
    public const string FilterAll = "В App Store";
    public const string FilterRemoved = "Скрытые из App Store";
    public const string FilterAllAccounts = "Все аккаунты";
    public const string AddAccount = "Добавить Apple ID…";
    public const string FilterAnyState = "Любое состояние";
    public const string FilterUpdateAvailable = "Есть обновление";
    public const string FilterInLibrary = "В библиотеке";
    public const string FilterNotDownloaded = "Не скачано";
    public const string MarkNotInstalled = "Отметить не установленные";
    public const string DropHint = "Отпустите IPA, чтобы добавить в библиотеку";
    public const string ContextCopyBundle = "Скопировать bundle ID";
    public const string ContextRevealInFinder = "Показать в Проводнике";
    public const string ContextDeleteFromLibrary = "Удалить IPA из библиотеки";
    public const string DeleteConfirmTitle = "Удалить IPA из библиотеки?";
    public const string DeleteConfirmButton = "Удалить";
    public const string SelectAll = "Выбрать все";
    public const string ClearSelection = "Снять выбор";
    public const string Stop = "Остановить";
    public const string Log = "Лог";
    public const string About = "О программе";
    public const string CopyDiagnostics = "Скопировать диагностику";
    public const string Copied = "Скопировано";
    public const string SignInBanner = "Войдите в Apple ID, чтобы увидеть все покупки и скачивать приложения.";
    public const string RefreshingPurchases = "Обновляю список покупок…";
    public const string OnboardingTitle = "Приложения для iPhone и iPad";
    public const string OnboardingSubtitle = "Войдите в Apple ID — приложение покажет ваши покупки (включая удалённые из App Store), скачает нужные IPA и установит их на подключённое устройство.";
    public const string EmptyLibrary = "В библиотеке пока нет приложений. Войдите в Apple ID — появятся ваши покупки.";
    public const string EmptyPurchases = "Покупок пока нет. Нажмите «Обновить список покупок» в меню аккаунта.";
    public const string NothingFound = "Ничего не найдено.";
    public const string CheckUpdates = "Проверить обновления…";
    public const string UpdateNow = "Обновить";
    public const string UpdateWhatsNew = "Что нового";
    public const string UpdateChecking = "Проверяю обновления…";
    public const string UpdateInstalling = "Установка обновления и перезапуск…";
    public const string UpdateVerifying = "Проверка обновления…";
    public const string UpdateBusyWithQueue = "Дождитесь завершения установки приложений и повторите обновление.";
    public const string SignInRequiredForDownload = "Войдите в Apple ID, чтобы скачивать приложения.";
    public const string OrphanNote = "Нет в покупках этого Apple ID";
    public const string Disclaimer = "Неофициальное приложение, не связано с Apple. Используйте только для приложений, купленных вашим Apple ID.";
    public const string LicensesNote = "Лицензии и исходники: THIRD-PARTY-NOTICES.md в папке приложения.";
    public const string LogTitlePrefix = "Лог: ";
    public const string RowInLibrary = "В библиотеке";
    public const string RowNotDownloaded = "Не скачано";
    public const string Install = "Установить";
    public const string Update = "Обновить";
    public const string AddIpa = "Добавить IPA…";
    public const string ImportImazing = "Импортировать из iMazing…";
    public const string LibraryRefreshedCancelled = "Обновление библиотеки отменено.";
    public const string OpenRelease = "Открыть релиз";
    public const string ImportFailedTitle = "Ошибка импорта";
    public const string UnknownVersion = "—";
    public const string EmptyActiveStore = "В App Store приложений нет.";
    public const string RecoveryTabTitle = "Восстановление";
    public const string RecoveryTitle = "Снятые iOS приложения";
    public const string RecoverySubtitle = "Приложения, которые iOS сгрузила (offload), а App Store их больше не отдаёт. Можно восстановить из локальной библиотеки или из истории покупок.";
    public const string RecoveryEmpty = "Снятых iOS и удалённых из App Store приложений не найдено.";
    public const string RecoveryEmptyHint = "Если приложение есть в покупках, оно уже доступно в основном списке. Обновите список после разблокировки iPhone.";
    public const string RecoveryNoDevice = "Подключите iPhone или iPad и обновите список.";
    public const string RecoveryRemovedChip = "Удалено из App Store";
    public const string RecoveryLibrarySource = "Есть IPA в локальной библиотеке";
    public const string RecoveryPurchaseSource = "Есть в скрытой истории покупок";
    public const string RecoveryNoSource = "Нет IPA в библиотеке и в истории покупок";
    public const string HiddenFilterHint = "Приложения, скрытые из App Store, доступны в фильтре «Скрытые из App Store».";

    public static string InstallSelected(int count) => $"Установить выбранные ({count})";
    public static string RetryFailed(int count) => $"Повторить неудачные ({count})";
    public static string RecoveryInstallSelected(int count) => $"Восстановить выбранные ({count})";
    public static string RecoveryAction(RecoverySource source) => source switch
    {
        RecoverySource.Library => "Установить из библиотеки",
        RecoverySource.Purchase => "Скачать из истории",
        _ => "Указать IPA…",
    };
    public const string RecoveryPickIpaTitle = "Указать IPA";
    public static string FilterNotInstalled(string device) => $"Не установлено на {device}";
    public static string LibraryRefreshed(string name, string version) =>
        string.IsNullOrEmpty(version) ? $"«{name}» обновлён в библиотеке." : $"«{name}» обновлён в библиотеке до версии {version}.";
    public static string HiddenStoreNote(bool missingMetadata) =>
        missingMetadata ? "Скрыто из App Store · метаданные недоступны" : "Скрыто из App Store";
    public static string LibraryOutdatedNote(string libraryVersion, string latest) =>
        $"В библиотеке v{libraryVersion} · в App Store v{latest}";
    public static string RefreshLibraryAction(string latest) => $"Скачать свежую версию ({latest})";
    public static string DeleteConfirmMessage(string name) =>
        $"Файл «{name}» и его SINF/metadata/иконка будут удалены из библиотеки. Приложения на устройстве это не затронет.";
    public static string ImportedDropped(int count) => $"Добавлено в библиотеку: {count}.";
    public static string ImportedDroppedPartial(int imported, int failed) =>
        $"Добавлено в библиотеку: {imported}, не удалось: {failed}.";
    public static string ImportedDroppedFailed(int failed) => $"Не удалось добавить IPA: {failed}.";
    public static string DeletedFromLibrary(string name) => $"«{name}» удалён из библиотеки.";
    public static string UpdateAvailable(string version) => $"Доступно обновление {version}";
    public static string UpdateUpToDate(string version) => $"У вас последняя версия ({version}).";
    public static string UpdateDownloading(int percent) => $"Загрузка обновления… {percent}%";
    public static string ImportedFromImazing(int count) => $"Импортировано {count} приложений из iMazing.";
    public static string ImportedPartial(int imported, int failed) =>
        $"Импортировано {imported} приложений из iMazing, не удалось {failed}. Подробности — в диагностике.";
    public static string ImportFailed(int failed) =>
        $"Не удалось импортировать {failed} приложений из iMazing. Подробности — в диагностике.";
    public static string RowInstalled(string version, string device = "iPhone") => $"На {device} {version}";
    public static string RowUpdate(string installed, string target, string device = "iPhone") => $"На {device} {installed} → {target}";
    public static string RowNewer(string version, string device = "iPhone") => $"На {device} новее ({version})";
    public static string Skipped(string reason) => $"Пропущено: {reason}";

    public static string Summary(QueueSummary summary)
    {
        var parts = new List<string> { $"установлено {summary.Installed}" };
        if (summary.Skipped > 0) parts.Add($"пропущено {summary.Skipped}");
        if (summary.Failed > 0) parts.Add($"ошибок {summary.Failed}");
        if (summary.Cancelled > 0) parts.Add($"отменено {summary.Cancelled}");
        return "Готово: " + string.Join(", ", parts);
    }

    public static string StageShort(JobPhase phase)
    {
        switch (phase)
        {
            case QueuedPhase:
                return "в очереди";
            case DownloadingPhase d:
                if (d.TotalBytes > 0)
                {
                    var pct = (int)Math.Round((double)d.BytesRead / d.TotalBytes * 100);
                    var text = $"скачивание {pct}% · {ByteText(d.BytesRead)} / {ByteText(d.TotalBytes)}";
                    if (!string.IsNullOrEmpty(d.Speed)) text += $" · {d.Speed}";
                    return text;
                }
                return d.BytesRead > 0 ? $"скачивание {ByteText(d.BytesRead)}" : "скачивание";
            case InstallingPhase i:
                var ipct = (int)Math.Round(i.Progress * 100);
                return !string.IsNullOrEmpty(i.Stage) ? $"{StageName(i.Stage)} {ipct}%" : $"установка {ipct}%";
            case DonePhase:
                return "готово";
            case SkippedPhase s:
                return $"пропущено: {s.Reason}";
            case FailedPhase:
                return "ошибка";
            case CancelledPhase:
                return "отменено";
            default:
                return "";
        }
    }

    public static string StageName(string raw) => raw switch
    {
        "CreatingStagingDirectory" => "подготовка",
        "ExtractingPackage" => "распаковка",
        "InspectingPackage" => "проверка",
        "PreflightingApplication" => "подготовка",
        "VerifyingApplication" => "проверка подписи",
        "CreatingContainer" => "создание контейнера",
        "InstallingApplication" => "установка",
        "PostflightingApplication" => "завершение",
        "SandboxingApplication" => "настройка",
        "GeneratingApplicationMap" => "финализация",
        "InstallComplete" or "Complete" => "завершение",
        _ => "установка",
    };

    public static string PhaseText(JobPhase phase)
    {
        switch (phase)
        {
            case QueuedPhase:
                return "В очереди";
            case DownloadingPhase d:
                if (d.TotalBytes > 0)
                {
                    var pct = (int)Math.Round((double)d.BytesRead / d.TotalBytes * 100);
                    var text = $"Скачивание… {pct}% · {ByteText(d.BytesRead)} / {ByteText(d.TotalBytes)}";
                    if (!string.IsNullOrEmpty(d.Speed)) text += $" · {d.Speed}";
                    return text;
                }
                return d.BytesRead > 0 ? $"Скачивание… {ByteText(d.BytesRead)}" : "Скачивание…";
            case InstallingPhase i:
                return $"Установка… {(int)Math.Round(i.Progress * 100)}%";
            case DonePhase:
                return "Готово";
            case SkippedPhase s:
                return $"Пропущено: {s.Reason}";
            case FailedPhase f:
                return string.IsNullOrEmpty(f.Message) ? "Ошибка" : $"Ошибка: {f.Message}";
            case CancelledPhase:
                return "Отменено";
            default:
                return "";
        }
    }

    public static string ByteText(long bytes)
    {
        if (bytes < 1024) return $"{bytes} Б";
        if (bytes < 1024L * 1024) return $"{FormatNumber(bytes / 1024.0)} КБ";
        if (bytes < 1024L * 1024 * 1024) return $"{FormatNumber(bytes / (1024.0 * 1024))} МБ";
        return $"{FormatNumber(bytes / (1024.0 * 1024 * 1024))} ГБ";
    }

    private static string FormatNumber(double value)
    {
        var formatted = value.ToString("0.#", CultureInfo.InvariantCulture);
        return formatted.Replace('.', ',');
    }

    public static string DeviceWord(DeviceInfo? device)
    {
        if (device == null) return "iPhone";
        var haystack = ((device.ProductType ?? "") + " " + device.Name).ToLowerInvariant();
        return haystack.Contains("ipad") ? "iPad" : "iPhone";
    }
}
