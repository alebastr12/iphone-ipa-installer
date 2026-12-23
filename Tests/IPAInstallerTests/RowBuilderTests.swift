import Foundation
import Testing
@testable import IPAInstallerCore

private func lib(_ bid: String, name: String? = nil, appID: Int64?, version: String) -> LibraryEntry {
    LibraryEntry(bundleID: bid, appID: appID, name: name ?? bid, version: version, build: "1", executable: "X",
                 minimumOS: nil, fileName: "\(bid).ipa", size: 1, mtime: 1, iconFile: nil, accountID: nil,
                 dsid: nil, sinfFiles: [], metadataFile: nil, hasEmbeddedSinf: false, source: "imazing", addedAt: 1)
}

@Test func hiddenPurchaseWithoutLibraryIsNotDownloaded() {
    let p = PurchaseItem(appId: 492224193, bundleId: "", name: "СберБанк Онлайн", version: nil, purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
    let rows = RowBuilder.build(purchases: [p], library: [:], installed: [:], isSignedIn: true)
    #expect(rows.count == 1)
    #expect(rows[0].id == "app:492224193")
    #expect(rows[0].bundleID == nil)
    #expect(rows[0].state == .notDownloaded(target: nil))
    #expect(rows[0].isHiddenPurchase)
    #expect(rows[0].isInActivePurchases)
}

@Test func hiddenPurchaseMergesWithLibraryByAppId() {
    let p = PurchaseItem(appId: 492224193, bundleId: "", name: "СберБанк Онлайн", version: nil, purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
    let e = lib("ru.sberbank.onlineiphone", appID: 492224193, version: "12.15.0")
    let rows = RowBuilder.build(purchases: [p], library: [e.bundleID: e], installed: ["ru.sberbank.onlineiphone": "12.15.0"], isSignedIn: true)
    #expect(rows.count == 1)
    #expect(rows[0].id == "app:492224193")
    #expect(rows[0].bundleID == "ru.sberbank.onlineiphone")
    #expect(rows[0].state == .installed(installed: "12.15.0", target: "12.15.0"))
    #expect(rows[0].library?.bundleID == "ru.sberbank.onlineiphone")
}

@Test func libraryOnlyOrphanAndSignedOutRows() {
    let orphan = lib("com.bscmsc.vsepoluchitsy", name: "Все просто", appID: 1673509494, version: "17.3.6")
    let p = PurchaseItem(appId: 417281773, bundleId: "ru.avito.app", name: "Авито", version: "200.5", purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: nil)
    let rows = RowBuilder.build(purchases: [p], library: [orphan.bundleID: orphan], installed: ["com.bscmsc.vsepoluchitsy": "17.3.0", "ru.avito.app": "191.0"], isSignedIn: true)
    #expect(rows.map(\.id) == ["app:417281773", "lib:com.bscmsc.vsepoluchitsy"])
    #expect(rows[0].state == .updateAvailable(installed: "191.0", target: "200.5"))
    #expect(rows[1].state == .updateAvailable(installed: "17.3.0", target: "17.3.6"))
    #expect(rows[1].name == "Все просто")
    #expect(!rows[1].isInActivePurchases)
    let signedOut = RowBuilder.build(purchases: [p], library: [orphan.bundleID: orphan], installed: [:], isSignedIn: false)
    #expect(signedOut.map(\.id) == ["lib:com.bscmsc.vsepoluchitsy"])
    #expect(signedOut[0].state == .inLibrary(version: "17.3.6"))
}

@Test func newerOnDeviceAndFilteringAndSorting() {
    let a = PurchaseItem(appId: 1, bundleId: "ru.avito.app", name: "Авито", version: "200.5", purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: nil)
    let b = PurchaseItem(appId: 2, bundleId: "com.x.app", name: "Бета", version: "2.0", purchaseDate: nil, platforms: ["iphone", "ipad"], hiddenFromStorefront: nil)
    let mac = PurchaseItem(appId: 3, bundleId: "com.apple.configurator.ui", name: "Apple Configurator", version: "2.21", purchaseDate: nil, platforms: ["macos"], hiddenFromStorefront: nil)
    let rows = RowBuilder.build(purchases: [b, mac, a], library: [:], installed: ["ru.avito.app": "201.0"], isSignedIn: true)
    #expect(rows.map(\.name) == ["Авито", "Бета"])
    #expect(rows[0].state == .newerOnDevice(installed: "201.0", target: "200.5"))
    #expect(rows[1].state == .notDownloaded(target: "2.0"))
}

@Test func removedFromStoreFlagCoversHiddenPurchasesAndLibraryOnly() {
    let hidden = PurchaseItem(appId: 1, bundleId: "", name: "СберБанк", version: nil, purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
    let visible = PurchaseItem(appId: 2, bundleId: "com.x.app", name: "Видимое", version: "1.0", purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: false)
    let orphan = lib("com.bscmsc.vsepoluchitsy", name: "Все просто", appID: 1673509494, version: "17.3.6")
    let rows = RowBuilder.build(purchases: [hidden, visible], library: [orphan.bundleID: orphan], installed: [:], isSignedIn: true)
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    #expect(byID["app:1"]?.isRemovedFromStore == true)
    #expect(byID["app:2"]?.isRemovedFromStore == false)
    #expect(byID["lib:com.bscmsc.vsepoluchitsy"]?.isRemovedFromStore == true)
}

@Test func addFundsPurchaseHistoryRecordsAreNotShownAsApps() {
    let topUp = PurchaseItem(appId: 82084114057631, bundleId: "", name: "1 000 RUB Add Funds to Apple Account", version: nil, purchaseDate: "2022-03-06 00:00:00", platforms: ["iphone"], hiddenFromStorefront: true)
    let topUpKzt = PurchaseItem(appId: 82094195138384, bundleId: "", name: "₸5 000,00 Add Funds to Apple Account", version: nil, purchaseDate: "2026-11-12 00:00:00", platforms: ["iphone"], hiddenFromStorefront: true)
    let app = PurchaseItem(appId: 1269004107, bundleId: "", name: "1HD Music Television", version: nil, purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
    let futureApp = PurchaseItem(appId: 12_345_678_901, bundleId: "", name: "Future App", version: nil, purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
    let rows = RowBuilder.build(purchases: [topUp, topUpKzt, app, futureApp], library: [:], installed: [:], isSignedIn: true)
    #expect(rows.map(\.id) == ["app:1269004107", "app:12345678901"])
}


@Test func missingOrEmptyPlatformsAreTreatedAsIPhoneCompatible() {
    let nilPlatforms = PurchaseItem(appId: 1, bundleId: "com.a.app", name: "A", version: "1.0", purchaseDate: nil, platforms: nil, hiddenFromStorefront: nil)
    let emptyPlatforms = PurchaseItem(appId: 2, bundleId: "com.b.app", name: "B", version: "1.0", purchaseDate: nil, platforms: [], hiddenFromStorefront: nil)
    let rows = RowBuilder.build(purchases: [nilPlatforms, emptyPlatforms], library: [:], installed: [:], isSignedIn: true)
    #expect(rows.map(\.id).sorted() == ["app:1", "app:2"])
}

@Test func libraryOutdatedDetection() {
    let p = PurchaseItem(appId: 10, bundleId: "com.x.app", name: "X", version: "2.0", purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: nil)
    let old = lib("com.x.app", name: "X", appID: 10, version: "1.0")
    let fresh = lib("com.x.app", name: "X", appID: 10, version: "2.0")
    let rowsOld = RowBuilder.build(purchases: [p], library: [old.bundleID: old], installed: [:], isSignedIn: true)
    #expect(rowsOld[0].libraryIsOutdated)
    let rowsFresh = RowBuilder.build(purchases: [p], library: [fresh.bundleID: fresh], installed: [:], isSignedIn: true)
    #expect(!rowsFresh[0].libraryIsOutdated)
    let onlyLib = RowBuilder.build(purchases: [], library: [old.bundleID: old], installed: [:], isSignedIn: false)
    #expect(!onlyLib[0].libraryIsOutdated)
}

@Test func multiAccountRowsCarryAccountAndDedupe() {
    let a = PurchaseItem(appId: 1, bundleId: "com.a.app", name: "A", version: "1.0", purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: nil)
    let shared = PurchaseItem(appId: 2, bundleId: "com.s.app", name: "Shared", version: "1.0", purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: nil)
    let b = PurchaseItem(appId: 3, bundleId: "com.b.app", name: "B", version: "1.0", purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: nil)
    let orphan = lib("com.orphan.app", name: "Orphan", appID: 9, version: "1.0")
    let rows = RowBuilder.build(accounts: [
        AccountPurchases(accountID: "acc1", email: "one@example.com", purchases: [a, shared]),
        AccountPurchases(accountID: "acc2", email: "two@example.com", purchases: [shared, b]),
    ], library: [orphan.bundleID: orphan], installed: [:], isSignedIn: true)
    let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.name, $0) })
    #expect(byName["A"]?.id == "app:acc1:1")
    #expect(byName["A"]?.accountID == "acc1")
    #expect(byName["A"]?.accountEmail == "one@example.com")
    #expect(byName["Shared"]?.accountID == "acc1")
    #expect(byName["B"]?.accountID == "acc2")
    #expect(rows.filter { $0.name == "Shared" }.count == 1)
    #expect(byName["Orphan"]?.accountID == nil)
    #expect(rows.count == 4)
}
