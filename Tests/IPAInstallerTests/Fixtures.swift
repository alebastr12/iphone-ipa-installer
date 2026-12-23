import Foundation

func runSync(_ exe: String, _ args: [String], cwd: URL? = nil) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    if let cwd { p.currentDirectoryURL = cwd }
    try p.run()
    p.waitUntilExit()
    if p.terminationStatus != 0 {
        throw NSError(domain: "fixture", code: Int(p.terminationStatus))
    }
}

/// Создаёт IPA: Payload/<executable>.app/Info.plist (+SC_Info/<executable>.sinf, iTunesMetadata.plist при заданных параметрах).
func makeIPA(at url: URL, bundleID: String, name: String, version: String, build: String,
             executable: String, minimumOS: String = "14.0", itemID: Int64? = nil,
             embeddedSinf: Data? = nil) throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("ipafixture-\(UUID().uuidString)")
    let app = work.appendingPathComponent("Payload/\(executable).app")
    try fm.createDirectory(at: app, withIntermediateDirectories: true)
    var info: [String: Any] = [
        "CFBundleIdentifier": bundleID,
        "CFBundleDisplayName": name,
        "CFBundleName": name,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "CFBundleExecutable": executable,
        "MinimumOSVersion": minimumOS,
    ]
    if name.isEmpty { info.removeValue(forKey: "CFBundleDisplayName") }
    let infoData = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
    try infoData.write(to: app.appendingPathComponent("Info.plist"))
    if let embeddedSinf {
        let sc = app.appendingPathComponent("SC_Info")
        try fm.createDirectory(at: sc, withIntermediateDirectories: true)
        try embeddedSinf.write(to: sc.appendingPathComponent("\(executable).sinf"))
    }
    if let itemID {
        let meta = try PropertyListSerialization.data(
            fromPropertyList: ["itemId": itemID, "softwareVersionBundleId": bundleID], format: .binary, options: 0)
        try meta.write(to: work.appendingPathComponent("iTunesMetadata.plist"))
    }
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? fm.removeItem(at: url)
    try runSync("/usr/bin/zip", ["-qry", url.path, "Payload"] + (itemID != nil ? ["iTunesMetadata.plist"] : []), cwd: work)
    try? fm.removeItem(at: work)
}
