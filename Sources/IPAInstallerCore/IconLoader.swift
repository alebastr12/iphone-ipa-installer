import Foundation

public enum IconLoader {
    public static func artworkURL(fromLookupJSON data: Data) -> URL? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = object["results"] as? [[String: Any]],
              let first = results.first else { return nil }
        let high = (first["artworkUrl512"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let low = (first["artworkUrl100"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (high ?? low).flatMap(URL.init(string:))
    }

    public static func iconData(forBundleID bundleID: String, session: URLSession = .shared) async -> Data? {
        guard let encoded = bundleID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        for country in ["us", "ru"] {
            guard let lookupURL = URL(string: "https://itunes.apple.com/lookup?bundleId=\(encoded)&country=\(country)") else { continue }
            var lookupRequest = URLRequest(url: lookupURL)
            lookupRequest.timeoutInterval = 10
            guard let (data, _) = try? await session.data(for: lookupRequest),
                  let artwork = artworkURL(fromLookupJSON: data) else { continue }
            var imageRequest = URLRequest(url: artwork)
            imageRequest.timeoutInterval = 15
            if let (imageData, _) = try? await session.data(for: imageRequest), !imageData.isEmpty {
                return imageData
            }
        }
        return nil
    }
}
