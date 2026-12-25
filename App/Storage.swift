import CoreLocation
import Foundation

struct ImageFiles {
    let image: Data
    let trustCache: Data
    let manifest: Data
}

struct SavedRoute: Codable, Identifiable {
    var id = UUID()
    var name: String
    var points: [[Double]]

    var coordinates: [CLLocationCoordinate2D] {
        points.filter { $0.count == 2 }.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
    }
}

enum Storage {
    private static func folder() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var url = base.appendingPathComponent("JoyRoute", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // 配對檔是信任憑證，不放進備份。
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url
    }

    private static func write(_ data: Data, _ name: String) throws {
        try data.write(to: folder().appendingPathComponent(name),
                       options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func read(_ name: String) -> Data? {
        guard let url = try? folder().appendingPathComponent(name) else { return nil }
        return try? Data(contentsOf: url)
    }

    static var pairing: Data? { read("pairing.plist") }
    static func savePairing(_ data: Data) throws { try write(data, "pairing.plist") }
    static func deletePairing() {
        if let url = try? folder().appendingPathComponent("pairing.plist") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    static var loopbackKeys: Data? { read("loopback.json") }
    static func saveLoopbackKeys(_ data: Data) throws { try write(data, "loopback.json") }

    static func loadRoutes() -> [SavedRoute] {
        guard let data = read("routes.json") else { return [] }
        return (try? JSONDecoder().decode([SavedRoute].self, from: data)) ?? []
    }
    static func saveRoutes(_ routes: [SavedRoute]) throws {
        try write(JSONEncoder().encode(routes), "routes.json")
    }

    // Apple 開發者映像的公開鏡像；掛載時 iPhone 會向 Apple 驗證簽章。
    private static let imageBase =
        "https://github.com/doronz88/DeveloperDiskImage/raw/refs/heads/main/PersonalizedImages/Xcode_iOS_DDI_Personalized/"

    static func imageFiles() async throws -> ImageFiles {
        ImageFiles(image: try await fetch("Image.dmg"),
                   trustCache: try await fetch("Image.dmg.trustcache"),
                   manifest: try await fetch("BuildManifest.plist"))
    }

    static func deleteImage() {
        for name in ["Image.dmg", "Image.dmg.trustcache", "BuildManifest.plist"] {
            if let url = try? folder().appendingPathComponent(name) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private static func fetch(_ name: String) async throws -> Data {
        if let cached = read(name), !cached.isEmpty { return cached }
        guard let url = URL(string: imageBase + name) else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
            throw URLError(.badServerResponse)
        }
        try write(data, name)
        return data
    }
}
