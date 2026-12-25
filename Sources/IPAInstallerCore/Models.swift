import Foundation

public struct EngineAccount: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let email: String
    public let name: String?
    public let storefront: String?
    public let dsid: String?
    public let authenticated: Bool
    public let active: Bool?
}

public struct PurchaseItem: Codable, Equatable, Sendable {
    public let appId: Int64
    public let bundleId: String?
    public let name: String
    public let version: String?
    public let purchaseDate: String?
    public let platforms: [String]?
    public let hiddenFromStorefront: Bool?
}

public enum DeviceTransport: String, Equatable, Sendable {
    case usb
    case network
}

public struct DeviceInfo: Codable, Equatable, Identifiable, Sendable {
    public let udid: String
    public let name: String
    public let productVersion: String?
    public let productType: String?
    public let paired: Bool?
    public let usb: Bool?
    public let wireless: Bool?
    public let network: Bool?
    public let batteryPercent: Int?
    public let onPower: Bool?

    public init(udid: String, name: String, productVersion: String? = nil, productType: String? = nil,
                paired: Bool? = nil, usb: Bool? = nil, wireless: Bool? = nil,
                network: Bool? = nil, batteryPercent: Int? = nil, onPower: Bool? = nil) {
        self.udid = udid
        self.name = name
        self.productVersion = productVersion
        self.productType = productType
        self.paired = paired
        self.usb = usb
        self.wireless = wireless
        self.network = network
        self.batteryPercent = batteryPercent
        self.onPower = onPower
    }

    public var id: String { udid }

    /// USB предпочтительнее, если устройство видно и по кабелю; иначе — сеть (Wi-Fi).
    public var transport: DeviceTransport {
        if usb == true { return .usb }
        if network == true || wireless == true { return .network }
        return .usb
    }
}

public struct InstalledApp: Equatable, Sendable {
    public let bundleID: String
    public let version: String
    public let displayName: String?

    public init(bundleID: String, version: String, displayName: String?) {
        self.bundleID = bundleID
        self.version = version
        self.displayName = displayName
    }
}

public struct LibraryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var appID: Int64?
    public var name: String
    public var version: String
    public var build: String
    public var executable: String
    public var minimumOS: String?
    public var fileName: String
    public var size: Int64
    public var mtime: Double
    public var iconFile: String?
    public var accountID: String?
    public var dsid: String?
    public var sinfFiles: [String]
    public var metadataFile: String?
    public var hasEmbeddedSinf: Bool
    public var source: String
    public var addedAt: Double
}

public enum RowState: Equatable, Sendable {
    case installed(installed: String, target: String?)
    case updateAvailable(installed: String, target: String)
    case newerOnDevice(installed: String, target: String)
    case inLibrary(version: String)
    case notDownloaded(target: String?)
}

public struct AppRow: Equatable, Identifiable, Sendable {
    public let id: String
    public let appId: Int64?
    public var bundleID: String?
    public var name: String
    public var targetVersion: String?
    public var installedVersion: String?
    public var state: RowState
    public var isInActivePurchases: Bool
    public var isHiddenPurchase: Bool
    public var purchase: PurchaseItem?
    public var library: LibraryEntry?
    public var accountID: String? = nil
    public var accountEmail: String? = nil

    public init(id: String, appId: Int64?, bundleID: String?, name: String, targetVersion: String?,
                installedVersion: String?, state: RowState, isInActivePurchases: Bool, isHiddenPurchase: Bool,
                purchase: PurchaseItem?, library: LibraryEntry?, accountID: String? = nil,
                accountEmail: String? = nil) {
        self.id = id
        self.appId = appId
        self.bundleID = bundleID
        self.name = name
        self.targetVersion = targetVersion
        self.installedVersion = installedVersion
        self.state = state
        self.isInActivePurchases = isInActivePurchases
        self.isHiddenPurchase = isHiddenPurchase
        self.purchase = purchase
        self.library = library
        self.accountID = accountID
        self.accountEmail = accountEmail
    }

    /// Приложение удалено из App Store (скрыто из витрины) либо есть только в локальной
    /// библиотеке и отсутствует в покупках активного Apple ID.
    public var isRemovedFromStore: Bool {
        if let purchase { return purchase.hiddenFromStorefront == true }
        return !isInActivePurchases
    }

    /// В библиотеке лежит IPA старее, чем последняя версия в App Store (по списку покупок).
    public var libraryIsOutdated: Bool {
        guard let purchase, let library else { return false }
        let latest = purchase.version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !latest.isEmpty else { return false }
        return Version.compare(library.version, latest) == .orderedAscending
    }
}

public enum JobPhase: Equatable, Sendable {
    case queued
    case downloading(bytesRead: Int64, totalBytes: Int64, speed: String?)
    case installing(progress: Double, stage: String?)
    case done
    case skipped(reason: String)
    case failed(message: String, log: String)
    case cancelled
}

public struct JobUpdate: Equatable, Sendable {
    public let rowID: String
    public let phase: JobPhase

    public init(rowID: String, phase: JobPhase) {
        self.rowID = rowID
        self.phase = phase
    }
}

public struct QueueSummary: Equatable, Sendable {
    public var installed: Int
    public var skipped: Int
    public var failed: Int
    public var cancelled: Int

    public init(installed: Int = 0, skipped: Int = 0, failed: Int = 0, cancelled: Int = 0) {
        self.installed = installed
        self.skipped = skipped
        self.failed = failed
        self.cancelled = cancelled
    }
}
