import Foundation
import IPAInstallerCore

enum Strings {
    static let appName = "IPA Installer"
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    static let startingEngine = "Запуск движка…"
    static let engineFailedTitle = "Движок не запустился"
    static let retry = "Повторить"
    static let noDevice = "Устройство не подключено"
    static let chooseDevice = "Выбрать устройство"
    static let noDeviceHint = "Подключите кабелем или по Wi-Fi, разблокируйте и нажмите «Доверять»"
    static let refresh = "Обновить"
    static let signIn = "Войти в Apple ID"
    static let signInShort = "Войти"
    static let confirm = "Подтвердить"
    static let cancel = "Отмена"
    static let close = "Закрыть"
    static let signOut = "Выйти"
    static let refreshPurchases = "Обновить список покупок"
    static let appleIDField = "Apple ID (email)"
    static let passwordField = "Пароль"
    static let codeField = "Код 2FA (6 цифр)"
    static let signInHint = "Код из приложения или СМС"
    static let signInEmptyFields = "Введите Apple ID и пароль."
    static let signInCodeEmpty = "Введите код 2FA."
    static let signInEngineNotReady = "Движок ещё не запущен. Подождите пару секунд и попробуйте снова."
    static let engineNotResponding = "Движок не отвечает. Нажмите «Повторить», чтобы перезапустить его."
    static let signInInProgress = "Вход…"
    static let searchPlaceholder = "Поиск"
    static let filterAll = "В App Store"
    static let filterRemoved = "Скрытые из App Store"
    static let filterAllAccounts = "Все аккаунты"
    static let tabApps = "Приложения"
    static let recoveryTab = "Восстановление"
    static let recoveryTitle = "Снятые iOS приложения"
    static let recoverySubtitle = "Приложения, которые iOS сгрузила (offload), а App Store их больше не отдаёт. Можно восстановить из локальной библиотеки или из истории покупок."
    static let recoveryEmpty = "Снятых iOS и удалённых из App Store приложений не найдено."
    static let recoveryEmptyHint = "Если приложение есть в покупках, оно уже доступно в основном списке. Обновите список после разблокировки iPhone."
    static let recoveryNoDevice = "Подключите iPhone или iPad и обновите список."
    static let recoveryRemovedChip = "Удалено из App Store"
    static let recoveryLibrarySource = "Есть IPA в локальной библиотеке"
    static let recoveryPurchaseSource = "Есть в скрытой истории покупок"
    static let recoveryNoSource = "Нет IPA в библиотеке и в истории покупок"
    static let recoveryPickIpaTitle = "Указать IPA"
    static let hiddenFilterHint = "Приложения, скрытые из App Store, доступны в фильтре «Скрытые из App Store»."
    static let addAccount = "Добавить Apple ID…"
    static let filterAnyState = "Любое состояние"
    static func filterNotInstalled(device: String) -> String { "Не установлено на \(device)" }
    static let filterUpdateAvailable = "Есть обновление"
    static let filterInLibrary = "В библиотеке"
    static let filterNotDownloaded = "Не скачано"
    static let markNotInstalled = "Отметить не установленные"
    static let find = "Найти"
    static let dropHint = "Отпустите IPA, чтобы добавить в библиотеку"
    static let contextCopyBundle = "Скопировать bundle ID"
    static let contextRevealInFinder = "Показать в Finder"
    static let contextDeleteFromLibrary = "Удалить IPA из библиотеки"
    static let deleteConfirmTitle = "Удалить IPA из библиотеки?"
    static let deleteConfirmButton = "Удалить"
    static let selectAll = "Выбрать все"
    static let clearSelection = "Снять выбор"
    static let stop = "Остановить"
    static let log = "Лог"
    static let about = "О программе"
    static let copyDiagnostics = "Скопировать диагностику"
    static let copied = "Скопировано"
    static let signInBanner = "Войдите в Apple ID, чтобы увидеть все покупки и скачивать приложения."
    static let refreshingPurchases = "Обновляю список покупок…"
    static let onboardingTitle = "Приложения для iPhone и iPad"
    static let onboardingSubtitle = "Войдите в Apple ID — приложение покажет ваши покупки (включая удалённые из App Store), скачает нужные IPA и установит их на подключённое устройство."
    static let emptyLibrary = "В библиотеке пока нет приложений. Войдите в Apple ID — появятся ваши покупки."
    static let emptyPurchases = "Покупок пока нет. Нажмите «Обновить список покупок» в меню аккаунта."
    static let nothingFound = "Ничего не найдено."
    static let checkUpdates = "Проверить обновления…"
    static let updateNow = "Обновить"
    static let updateWhatsNew = "Что нового"
    static let updateChecking = "Проверяю обновления…"
    static let updateVerifying = "Проверка обновления…"
    static let updateInstalling = "Установка обновления и перезапуск…"
    static let updateBusyWithQueue = "Дождитесь завершения установки приложений и повторите обновление."
    static let thirdPartyNotices = "Лицензии сторонних компонентов"
    static let signInRequiredForDownload = "Войдите в Apple ID, чтобы скачивать приложения."
    static let orphanNote = "Нет в покупках этого Apple ID"
    static let disclaimer = "Неофициальное приложение, не связано с Apple. Используйте только для приложений, купленных вашим Apple ID."
    static let licensesNote = "Лицензии и исходники: THIRD-PARTY-NOTICES.md в бандле приложения."
    static let logTitlePrefix = "Лог: "
    static let rowInLibrary = "В библиотеке"
    static let rowNotDownloaded = "Не скачано"
    static let install = "Установить"
    static func recoverSelected(_ count: Int) -> String { "Восстановить выбранные (\(count))" }
    static func recoveryAction(_ source: RecoverySource) -> String {
        switch source {
        case .library: return "Установить из библиотеки"
        case .purchase: return "Скачать из истории"
        case .none: return "Указать IPA…"
        }
    }
    static func recoverySourceText(_ source: RecoverySource) -> String {
        switch source {
        case .library: return recoveryLibrarySource
        case .purchase: return recoveryPurchaseSource
        case .none: return recoveryNoSource
        }
    }
    static let update = "Обновить"
    static let purchasedAt = "Покупка: "

    static func installSelected(_ count: Int) -> String { "Установить выбранные (\(count))" }
    static func retryFailed(_ count: Int) -> String { "Повторить неудачные (\(count))" }
    static let libraryRefreshCancelled = "Обновление библиотеки отменено."
    static func libraryRefreshed(_ name: String, version: String) -> String {
        version.isEmpty ? "«\(name)» обновлён в библиотеке." : "«\(name)» обновлён в библиотеке до версии \(version)."
    }
    static func libraryOutdatedNote(_ libraryVersion: String, _ latest: String) -> String {
        "В библиотеке v\(libraryVersion) · в App Store v\(latest)"
    }
    static func refreshLibraryAction(_ latest: String) -> String { "Скачать свежую версию (\(latest))" }
    static func deleteConfirmMessage(_ name: String) -> String {
        "Файл «\(name)» и его SINF/metadata/иконка будут удалены из библиотеки. Приложения на устройстве это не затронет."
    }
    static func importedDropped(_ count: Int) -> String { "Добавлено в библиотеку: \(count)." }
    static func importedDroppedPartial(_ imported: Int, failed: Int) -> String {
        "Добавлено в библиотеку: \(imported), не удалось: \(failed)."
    }
    static func importedDroppedFailed(_ failed: Int) -> String { "Не удалось добавить IPA: \(failed)." }
    static func deletedFromLibrary(_ name: String) -> String { "«\(name)» удалён из библиотеки." }
    static func updateAvailable(_ version: String) -> String { "Доступно обновление \(version)" }
    static func updateUpToDate(_ version: String) -> String { "У вас последняя версия (\(version))." }
    static func updateDownloading(_ percent: Int) -> String { "Загрузка обновления… \(percent)%" }
    static func importedFromImazing(_ count: Int) -> String { "Импортировано \(count) приложений из iMazing." }
    static func importedPartial(_ imported: Int, failed: Int) -> String {
        "Импортировано \(imported) приложений из iMazing, не удалось \(failed). Подробности — в диагностике."
    }
    static func importFailed(_ failed: Int) -> String {
        "Не удалось импортировать \(failed) приложений из iMazing. Подробности — в диагностике."
    }
    static func hiddenStoreNote(missingMetadata: Bool) -> String {
        missingMetadata ? "Скрыто из App Store · метаданные недоступны" : "Скрыто из App Store"
    }
    static func rowInstalled(_ version: String, device: String = "iPhone") -> String { "На \(device) \(version)" }
    static func rowUpdate(installed: String, target: String, device: String = "iPhone") -> String { "На \(device) \(installed) → \(target)" }
    static func rowNewer(_ version: String, device: String = "iPhone") -> String { "На \(device) новее (\(version))" }
    static func skipped(_ reason: String) -> String { "Пропущено: \(reason)" }

    static func summary(_ summary: QueueSummary) -> String {
        var parts = ["установлено \(summary.installed)"]
        if summary.skipped > 0 { parts.append("пропущено \(summary.skipped)") }
        if summary.failed > 0 { parts.append("ошибок \(summary.failed)") }
        if summary.cancelled > 0 { parts.append("отменено \(summary.cancelled)") }
        return "Готово: " + parts.joined(separator: ", ")
    }

    static func stageShort(_ phase: JobPhase) -> String {
        switch phase {
        case .queued:
            return "в очереди"
        case .downloading(let read, let total, let speed):
            if total > 0 {
                let pct = Int((Double(read) / Double(total) * 100).rounded())
                var text = "скачивание \(pct)% · \(byteText(read)) / \(byteText(total))"
                if let speed, !speed.isEmpty { text += " · \(speed)" }
                return text
            }
            return read > 0 ? "скачивание \(byteText(read))" : "скачивание"
        case .installing(let progress, let stage):
            let pct = Int((progress * 100).rounded())
            if let stage, !stage.isEmpty { return "\(stageName(stage)) \(pct)%" }
            return "установка \(pct)%"
        case .done:
            return "готово"
        case .skipped(let reason):
            return "пропущено: \(reason)"
        case .failed:
            return "ошибка"
        case .cancelled:
            return "отменено"
        }
    }

    static func stageName(_ raw: String) -> String {
        switch raw {
        case "CreatingStagingDirectory": return "подготовка"
        case "ExtractingPackage": return "распаковка"
        case "InspectingPackage": return "проверка"
        case "PreflightingApplication": return "подготовка"
        case "VerifyingApplication": return "проверка подписи"
        case "CreatingContainer": return "создание контейнера"
        case "InstallingApplication": return "установка"
        case "PostflightingApplication": return "завершение"
        case "SandboxingApplication": return "настройка"
        case "GeneratingApplicationMap": return "финализация"
        case "InstallComplete", "Complete": return "завершение"
        default: return "установка"
        }
    }

    static func phaseText(_ phase: JobPhase) -> String {
        switch phase {
        case .queued:
            return "В очереди"
        case .downloading(let read, let total, let speed):
            if total > 0 {
                let pct = Int((Double(read) / Double(total) * 100).rounded())
                var text = "Скачивание… \(pct)% · \(byteText(read)) / \(byteText(total))"
                if let speed, !speed.isEmpty { text += " · \(speed)" }
                return text
            }
            return read > 0 ? "Скачивание… \(byteText(read))" : "Скачивание…"
        case .installing(let progress, _):
            return "Установка… \(Int((progress * 100).rounded()))%"
        case .done:
            return "Готово"
        case .skipped(let reason):
            return "Пропущено: \(reason)"
        case .failed(let message, _):
            return message.isEmpty ? "Ошибка" : "Ошибка: \(message)"
        case .cancelled:
            return "Отменено"
        }
    }

    static func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
