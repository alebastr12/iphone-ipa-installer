import Foundation

public protocol EngineClientProtocol: Sendable {
    func status() async throws -> EngineStatus
    func login(email: String, password: String, authCode: String?, loginAttemptId: String?) async throws -> LoginResponse
    func revoke(accountId: String) async throws
    func purchases(accountId: String, refresh: Bool) async throws -> PurchasesResponse
    func startDownload(accountId: String, appId: Int64, bundleId: String?, appName: String, outputDirectory: URL) async throws -> String
    func downloadStatus(jobId: String) async throws -> DownloadJobDTO
    func cancelDownload(jobId: String) async throws
    func devices() async throws -> [DeviceInfo]
}

public struct EngineClient: EngineClientProtocol {
    private let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL, session: URLSession? = nil) {
        self.baseURL = baseURL
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 300
            self.session = URLSession(configuration: config)
        }
    }

    public func status() async throws -> EngineStatus {
        let request = try makeRequest(path: "api/status", method: "GET", timeout: 15)
        let (data, http) = try await send(request)
        try ensureOK(data: data, http: http)
        return try decode(EngineStatus.self, from: data)
    }

    public func login(email: String, password: String, authCode: String?, loginAttemptId: String?) async throws -> LoginResponse {
        var body: [String: String] = [:]
        if !email.isEmpty { body["email"] = email }
        if !password.isEmpty { body["password"] = password }
        if let authCode, !authCode.isEmpty { body["authCode"] = authCode }
        if let loginAttemptId, !loginAttemptId.isEmpty { body["loginAttemptId"] = loginAttemptId }
        let request = try makeJSONRequest(path: "api/auth/login", body: body, timeout: 120)
        let (data, http) = try await send(request)
        if http.statusCode >= 400 {
            throw EngineError(message: errorMessage(from: data) ?? "Не удалось войти")
        }
        return try decode(LoginResponse.self, from: data)
    }

    public func revoke(accountId: String) async throws {
        let request = try makeRequest(path: "api/auth/revoke", method: "POST", query: [URLQueryItem(name: "accountId", value: accountId)], timeout: 30)
        let (data, http) = try await send(request)
        try ensureOK(data: data, http: http)
    }

    public func purchases(accountId: String, refresh: Bool) async throws -> PurchasesResponse {
        var query = [URLQueryItem(name: "accountId", value: accountId)]
        if refresh { query.append(URLQueryItem(name: "refresh", value: "1")) }
        let request = try makeRequest(path: "api/purchases", method: "GET", query: query, timeout: 180)
        let (data, http) = try await send(request)
        try ensureOK(data: data, http: http)
        // Сначала проверяем success/message: при success=false движок может не прислать items.
        struct Envelope: Decodable {
            let success: Bool?
            let message: String?
            let count: Int?
            let cached: Bool?
            let fetchedAt: TimeInterval?
            let items: [PurchaseItem]?
        }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw EngineError(message: "Не удалось разобрать ответ движка")
        }
        if envelope.success == false {
            throw EngineError(message: envelope.message ?? errorMessage(from: data) ?? "Не удалось получить список покупок")
        }
        return PurchasesResponse(success: true, count: envelope.count, cached: envelope.cached,
                                 fetchedAt: envelope.fetchedAt, items: envelope.items ?? [])
    }

    public func startDownload(accountId: String, appId: Int64, bundleId: String?, appName: String, outputDirectory: URL) async throws -> String {
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        var body: [String: Any] = [
            "accountId": accountId,
            "appId": appId,
            "appName": appName,
            "platform": "iphone",
            "outputPath": outputDirectory.path,
        ]
        if let bundleId, !bundleId.isEmpty { body["bundleId"] = bundleId }
        let request = try makeJSONRequest(path: "api/download", body: body, timeout: 30)
        let (data, http) = try await send(request)
        try ensureOK(data: data, http: http)
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let success = object?["success"] as? Bool, !success {
            throw EngineError(message: errorMessage(from: data) ?? "Не удалось начать скачивание")
        }
        guard let jobId = object?["jobId"] as? String, !jobId.isEmpty else {
            throw EngineError(message: "Движок не вернул идентификатор задачи скачивания")
        }
        return jobId
    }

    public func downloadStatus(jobId: String) async throws -> DownloadJobDTO {
        let request = try makeRequest(path: "api/download/status", method: "GET", query: [URLQueryItem(name: "jobId", value: jobId)], timeout: 30)
        let (data, http) = try await send(request)
        try ensureOK(data: data, http: http)
        return try decode(DownloadJobDTO.self, from: data)
    }

    public func cancelDownload(jobId: String) async throws {
        let request = try makeJSONRequest(path: "api/queue/cancel", body: ["jobId": jobId], timeout: 15)
        let (data, http) = try await send(request)
        try ensureOK(data: data, http: http)
    }

    public func devices() async throws -> [DeviceInfo] {
        struct Envelope: Decodable { let devices: [DeviceInfo]? }
        let request = try makeRequest(path: "api/install/devices", method: "GET", timeout: 20)
        let (data, http) = try await send(request)
        try ensureOK(data: data, http: http)
        return try decode(Envelope.self, from: data).devices ?? []
    }

    // MARK: - HTTP helpers

    private func makeURL(path: String, query: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw EngineError(message: "Некорректный адрес движка")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else {
            throw EngineError(message: "Некорректный адрес запроса")
        }
        return url
    }

    private func makeRequest(path: String, method: String, query: [URLQueryItem] = [], timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: try makeURL(path: path, query: query))
        request.httpMethod = method
        request.timeoutInterval = timeout
        return request
    }

    private func makeJSONRequest(path: String, body: [String: Any], timeout: TimeInterval) throws -> URLRequest {
        var request = try makeRequest(path: path, method: "POST", timeout: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw EngineError(message: "Некорректный ответ движка")
            }
            return (data, http)
        } catch let error as EngineError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            throw EngineError(message: error.localizedDescription)
        }
    }

    private func ensureOK(data: Data, http: HTTPURLResponse) throws {
        guard (200..<400).contains(http.statusCode) else {
            throw EngineError(message: errorMessage(from: data) ?? "Ошибка движка (HTTP \(http.statusCode))")
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw EngineError(message: "Не удалось разобрать ответ движка")
        }
    }

    private func errorMessage(from data: Data) -> String? {
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let message = object["message"] as? String, !message.isEmpty { return message }
            if let message = object["error"] as? String, !message.isEmpty { return message }
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(300))
    }
}
