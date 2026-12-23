import Foundation

public enum ErrorText {
    public static func loginMessage(for raw: String) -> String {
        let text = raw.lowercased()
        if text.contains("2fa") || text.contains("auth code") || text.contains("verification code") {
            return "Неверный или просроченный код 2FA. Попробуйте ещё раз."
        }
        if text.contains("expired") {
            return "Время входа истекло — начните вход заново."
        }
        if text.contains("credential") || text.contains("password") || text.contains("incorrect") {
            return "Неверный Apple ID или пароль."
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Не удалось войти. Попробуйте ещё раз." : "Не удалось войти: \(trimmed)"
    }

    public static func downloadMessage(for raw: String, appName: String) -> String {
        let text = raw.lowercased()
        if text.contains("license") {
            return "Приложение «\(appName)» не числится в покупках этого Apple ID."
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Не удалось скачать «\(appName)»: \(trimmed.isEmpty ? "неизвестная ошибка" : trimmed)"
    }

    public static func isConnectionFailure(_ raw: String) -> Bool {
        let text = raw.lowercased()
        return text.contains("could not connect") || text.contains("cannot connect") || text.contains("lockdownd")
            || text.contains("usbmuxd") || text.contains("mux error") || text.contains("not connected") || text.contains("disconnect")
            || text.contains("connection reset") || text.contains("connection refused") || text.contains("broken pipe")
            || text.contains("could not communicate")
    }

    public static func installMessage(for raw: String, network: Bool = false) -> String {
        let text = raw.lowercased()
        // Проверку подписи проверяем раньше общего "not found": сообщения вида
        // "sinf not found" или "ApplicationVerificationFailed ... not found" — это не
        // «устройство не найдено».
        if text.contains("verification") || text.contains("verify") || text.contains("sinf")
            || text.contains("applicationverificationfailed") || text.contains("0xe8008015") || text.contains("signature") {
            return "Не удалось установить: возможно, устройство вошло в другой Apple ID или IPA повреждён. Проверьте, что на устройстве выполнен вход под тем же Apple ID, и повторите."
        }
        if text.contains("locked") || text.contains("passcode") || text.contains("password required") {
            return "Устройство заблокировано — разблокируйте его и повторите установку."
        }
        if isConnectionFailure(raw) {
            if network {
                return "Не удалось подключиться к устройству по Wi-Fi. Проверьте, что устройство в той же сети Wi-Fi и включена синхронизация по Wi-Fi (Finder → устройство → «Показывать в Wi-Fi»), либо подключите кабель."
            }
            return "Устройство отключено или связь с ним потеряна. Подключите кабель, разблокируйте устройство и повторите."
        }
        if text.contains("no device") || text.contains("not found") || text.contains("device not found") {
            return "Устройство не найдено. Подключите кабель, разблокируйте устройство и нажмите «Доверять»."
        }
        if text.contains("space") || text.contains("storage") {
            return "На устройстве недостаточно свободного места."
        }
        if text.contains("trust") || text.contains("pair") || text.contains("denied") {
            return "Устройство не доверяет этому Mac: разблокируйте его и нажмите «Доверять»."
        }
        return "Не удалось установить приложение. Подробности — в логе."
    }

    public static func installedListMessage(for raw: String, network: Bool = false) -> String {
        let text = raw.lowercased()
        if network, text.contains("mux") || text.contains("lockdownd") || text.contains("could not connect") {
            return "Не удалось получить список приложений по Wi-Fi. Проверьте синхронизацию по Wi-Fi или подключите кабель."
        }
        if text.contains("no device") || text.contains("not found") {
            return "Устройство не найдено. Подключите кабель, разблокируйте устройство и нажмите «Доверять»."
        }
        if text.contains("locked") || text.contains("passcode") {
            return "Устройство заблокировано — разблокируйте его и повторите."
        }
        return "Не удалось получить список приложений на устройстве."
    }

    public static func logoutMessage(for raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Не удалось выйти из аккаунта." : "Не удалось выйти из аккаунта: \(trimmed)"
    }

    public static func purchasesMessage(for raw: String) -> String {
        let text = raw.lowercased()
        if text.contains("unauthorized") || text.contains("sign in") || text.contains("authenticated")
            || text.contains("keyring") || text.contains("password token") || text.contains("session") {
            return "Сессия истекла — войдите в Apple ID заново."
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty
            ? "Не удалось обновить список покупок."
            : "Не удалось обновить список покупок: \(trimmed)"
    }
}
