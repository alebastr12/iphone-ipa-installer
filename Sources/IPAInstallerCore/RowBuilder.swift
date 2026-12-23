import Foundation

public struct AccountPurchases: Equatable, Sendable {
    public let accountID: String
    public let email: String
    public let purchases: [PurchaseItem]

    public init(accountID: String, email: String, purchases: [PurchaseItem]) {
        self.accountID = accountID
        self.email = email
        self.purchases = purchases
    }
}

public enum RowBuilder {
    /// Объединённый список для нескольких Apple ID: ключ строки — (accountID, appId),
    /// одинаковые appId из разных аккаунтов показываются один раз (побеждает первый аккаунт).
    public static func build(accounts: [AccountPurchases], library: [String: LibraryEntry],
                             installed: [String: String], isSignedIn: Bool) -> [AppRow] {
        let activeAccounts = isSignedIn ? accounts : []

        var libraryByAppID: [Int64: LibraryEntry] = [:]
        for entry in library.values.sorted(by: { $0.bundleID < $1.bundleID }) {
            if let appID = entry.appID, libraryByAppID[appID] == nil {
                libraryByAppID[appID] = entry
            }
        }

        var seenAppIDs = Set<Int64>()
        var matchedLibraryIDs = Set<String>()
        var rows: [AppRow] = []

        for account in activeAccounts {
            for purchase in account.purchases where isIPhoneCompatible(purchase) && isApplicationPurchase(purchase) {
                if seenAppIDs.contains(purchase.appId) { continue }
                seenAppIDs.insert(purchase.appId)

                let purchaseBundleID = normalized(purchase.bundleId)
                let purchaseVersion = normalized(purchase.version)
                var entry: LibraryEntry?
                if let byAppID = libraryByAppID[purchase.appId] {
                    entry = byAppID
                } else if let bundleID = purchaseBundleID, let byBundle = library[bundleID] {
                    entry = byBundle
                }
                if let entry { matchedLibraryIDs.insert(entry.bundleID) }

                let bundleID = purchaseBundleID ?? entry?.bundleID
                let target = entry?.version ?? purchaseVersion
                let installedVersion = bundleID.flatMap { installed[$0] }
                let state = makeState(installedVersion: installedVersion, targetVersion: target, entry: entry)

                rows.append(AppRow(
                    id: "app:\(account.accountID):\(purchase.appId)",
                    appId: purchase.appId,
                    bundleID: bundleID,
                    name: purchase.name,
                    targetVersion: target,
                    installedVersion: installedVersion,
                    state: state,
                    isInActivePurchases: true,
                    isHiddenPurchase: purchase.hiddenFromStorefront == true,
                    purchase: purchase,
                    library: entry,
                    accountID: account.accountID,
                    accountEmail: account.email
                ))
            }
        }

        for entry in library.values.sorted(by: { $0.bundleID < $1.bundleID }) where !matchedLibraryIDs.contains(entry.bundleID) {
            let installedVersion = installed[entry.bundleID]
            let state = makeState(installedVersion: installedVersion, targetVersion: entry.version, entry: entry)
            rows.append(AppRow(
                id: "lib:\(entry.bundleID)",
                appId: entry.appID,
                bundleID: entry.bundleID,
                name: entry.name,
                targetVersion: entry.version,
                installedVersion: installedVersion,
                state: state,
                isInActivePurchases: false,
                isHiddenPurchase: false,
                purchase: nil,
                library: entry
            ))
        }

        return rows.sorted { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    public static func build(purchases: [PurchaseItem], library: [String: LibraryEntry],
                             installed: [String: String], isSignedIn: Bool) -> [AppRow] {
        let activePurchases = isSignedIn ? purchases : []
        let eligible = activePurchases.filter { isIPhoneCompatible($0) && isApplicationPurchase($0) }

        var libraryByAppID: [Int64: LibraryEntry] = [:]
        for entry in library.values.sorted(by: { $0.bundleID < $1.bundleID }) {
            if let appID = entry.appID, libraryByAppID[appID] == nil {
                libraryByAppID[appID] = entry
            }
        }

        var usedLibraryIDs = Set<String>()
        var rows: [AppRow] = []

        for purchase in eligible {
            let purchaseBundleID = normalized(purchase.bundleId)
            let purchaseVersion = normalized(purchase.version)

            var entry: LibraryEntry?
            if let byAppID = libraryByAppID[purchase.appId], !usedLibraryIDs.contains(byAppID.bundleID) {
                entry = byAppID
            } else if let bundleID = purchaseBundleID, let byBundle = library[bundleID], !usedLibraryIDs.contains(byBundle.bundleID) {
                entry = byBundle
            }
            if let entry { usedLibraryIDs.insert(entry.bundleID) }

            let bundleID = purchaseBundleID ?? entry?.bundleID
            let target = entry?.version ?? purchaseVersion
            let installedVersion = bundleID.flatMap { installed[$0] }
            let state = makeState(installedVersion: installedVersion, targetVersion: target, entry: entry)

            rows.append(AppRow(
                id: "app:\(purchase.appId)",
                appId: purchase.appId,
                bundleID: bundleID,
                name: purchase.name,
                targetVersion: target,
                installedVersion: installedVersion,
                state: state,
                isInActivePurchases: true,
                isHiddenPurchase: purchase.hiddenFromStorefront == true,
                purchase: purchase,
                library: entry
            ))
        }

        for entry in library.values.sorted(by: { $0.bundleID < $1.bundleID }) where !usedLibraryIDs.contains(entry.bundleID) {
            let installedVersion = installed[entry.bundleID]
            let state = makeState(installedVersion: installedVersion, targetVersion: entry.version, entry: entry)
            rows.append(AppRow(
                id: "lib:\(entry.bundleID)",
                appId: entry.appID,
                bundleID: entry.bundleID,
                name: entry.name,
                targetVersion: entry.version,
                installedVersion: installedVersion,
                state: state,
                isInActivePurchases: false,
                isHiddenPurchase: false,
                purchase: nil,
                library: entry
            ))
        }

        return rows.sorted { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    private static func makeState(installedVersion: String?, targetVersion: String?, entry: LibraryEntry?) -> RowState {
        if let installed = installedVersion {
            if let target = targetVersion {
                switch Version.compare(installed, target) {
                case .orderedAscending:
                    return .updateAvailable(installed: installed, target: target)
                case .orderedSame:
                    return .installed(installed: installed, target: target)
                case .orderedDescending:
                    return .newerOnDevice(installed: installed, target: target)
                }
            }
            return .installed(installed: installed, target: nil)
        }
        if let entry {
            return .inLibrary(version: entry.version)
        }
        return .notDownloaded(target: targetVersion)
    }

    private static func isIPhoneCompatible(_ purchase: PurchaseItem) -> Bool {
        guard let platforms = purchase.platforms, !platforms.isEmpty else { return true }
        return platforms.contains { $0.lowercased() == "iphone" || $0.lowercased() == "ipad" }
    }

    /// В историю покупок Apple попадают не только приложения, но и пополнения баланса
    /// Apple Account (огромные item-id вида 82084114057631 и имя «… Add Funds to Apple
    /// Account»). Такие записи не являются приложениями и в списке не показываются.
    private static func isApplicationPurchase(_ purchase: PurchaseItem) -> Bool {
        // У записей пополнения баланса item-id порядка 8e13, у приложений — до ~1e10.
        if purchase.appId <= 0 || purchase.appId >= 1_000_000_000_000 {
            return false
        }
        let name = purchase.name.lowercased()
        if name.contains("add funds to apple account")
            || name.contains("пополнить счет apple account")
            || name.contains("пополнить счёт apple account")
            || name.contains("пополнение счета apple account")
            || name.contains("пополнение счёта apple account") {
            return false
        }
        return true
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
