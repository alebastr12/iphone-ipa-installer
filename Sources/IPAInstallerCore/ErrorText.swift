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

    public static func installMessage(for raw: String) -> String {
        let text = raw.lowercased()
        if text.contains("no device") || text.contains("not found") || text.contains("device not found") {
            return "iPhone не найден. Подключите кабель, разблокируйте устройство и нажмите «Доверять»."
        }
        if text.contains("locked") || text.contains("passcode") || text.contains("password required") {
            return "iPhone заблокирован — разблокируйте его и повторите установку."
        }
        if text.contains("verification") || text.contains("verify") || text.contains("sinf")
            || text.contains("applicationverificationfailed") || text.contains("0xe8008015") || text.contains("signature") {
            return "Не удалось установить: возможно, iPhone вошёл в другой Apple ID или IPA повреждён. Проверьте, что на iPhone выполнен вход под тем же Apple ID, и повторите."
        }
        if text.contains("space") || text.contains("storage") {
            return "На iPhone недостаточно свободного места."
        }
        if text.contains("trust") || text.contains("pair") || text.contains("denied") {
            return "iPhone не доверяет этому Mac: разблокируйте его и нажмите «Доверять»."
        }
        return "Не удалось установить приложение. Подробности — в логе."
    }

    public static func installedListMessage(for raw: String) -> String {
        let text = raw.lowercased()
        if text.contains("no device") || text.contains("not found") {
            return "iPhone не найден. Подключите кабель, разблокируйте устройство и нажмите «Доверять»."
        }
        if text.contains("locked") || text.contains("passcode") {
            return "iPhone заблокирован — разблокируйте его и повторите."
        }
        return "Не удалось получить список приложений на iPhone."
    }
}
