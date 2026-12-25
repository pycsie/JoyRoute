import CryptoKit
import Foundation

/// 手機內的 WireGuard 隧道：產生金鑰、啟動 App 內的對端、輸出給 WireGuard App 的設定檔。
enum Loopback {
    private struct Keys: Codable {
        let server: Data
        let client: Data
    }

    private static func keys() throws -> Keys {
        if let data = Storage.loopbackKeys, let saved = try? JSONDecoder().decode(Keys.self, from: data) {
            return saved
        }
        let fresh = Keys(server: Curve25519.KeyAgreement.PrivateKey().rawRepresentation,
                         client: Curve25519.KeyAgreement.PrivateKey().rawRepresentation)
        try Storage.saveLoopbackKeys(JSONEncoder().encode(fresh))
        return fresh
    }

    private static func publicKey(_ privateKey: Data) throws -> Data {
        try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey).publicKey.rawRepresentation
    }

    static func start() throws {
        let keys = try keys()
        try Core.startLoopback(serverPrivate: keys.server, clientPublic: publicKey(keys.client))
    }

    static func configFile() throws -> URL {
        let keys = try keys()
        let text = """
        [Interface]
        PrivateKey = \(keys.client.base64EncodedString())
        Address = 10.7.0.10/32

        [Peer]
        PublicKey = \(try publicKey(keys.server).base64EncodedString())
        AllowedIPs = 10.7.0.1/32
        Endpoint = 127.0.0.1:51830
        PersistentKeepalive = 10

        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("JoyRoute.conf")
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}
