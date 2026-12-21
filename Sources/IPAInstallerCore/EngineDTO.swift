import Foundation

public struct EngineStatus: Codable, Equatable, Sendable {
    public let authenticated: Bool
    public let account: EngineAccount?
    public let accounts: [EngineAccount]
    public let activeAccountId: String?
    public let version: String?

    public init(authenticated: Bool, account: EngineAccount?, accounts: [EngineAccount],
                activeAccountId: String?, version: String?) {
        self.authenticated = authenticated
        self.account = account
        self.accounts = accounts
        self.activeAccountId = activeAccountId
        self.version = version
    }
}

public struct LoginResponse: Codable, Equatable, Sendable {
    public let success: Bool
    public let authCodeRequired: Bool?
    public let loginAttemptId: String?
    public let message: String?

    public init(success: Bool, authCodeRequired: Bool?, loginAttemptId: String?, message: String?) {
        self.success = success
        self.authCodeRequired = authCodeRequired
        self.loginAttemptId = loginAttemptId
        self.message = message
    }
}

public struct PurchasesResponse: Codable, Equatable, Sendable {
    public let success: Bool
    public let count: Int?
    public let cached: Bool?
    public let fetchedAt: TimeInterval?
    public let items: [PurchaseItem]

    public init(success: Bool, count: Int?, cached: Bool?, fetchedAt: TimeInterval?, items: [PurchaseItem]) {
        self.success = success
        self.count = count
        self.cached = cached
        self.fetchedAt = fetchedAt
        self.items = items
    }
}

public struct DownloadJobDTO: Decodable, Equatable, Sendable {
    public let id: String
    public let appName: String?
    public let bundleId: String?
    public let appId: Int64?
    public let version: String?
    public let progress: Double?
    public let bytesRead: Int64?
    public let totalBytes: Int64?
    public let speed: String?
    public let status: String
    public let error: String?
    public let warning: String?
    public let outputPath: String?
}

public struct EngineError: Error, Equatable, LocalizedError, Sendable {
    public let message: String

    public init(message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}
