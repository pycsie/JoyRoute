import CoreLocation
import Foundation

struct CoreError: LocalizedError {
    let code: Int32
    let detail: String

    var errorDescription: String? {
        let text: String
        switch code {
        case -2: text = "無法辨識這個配對檔，請重新產生後再匯入。"
        case -3: text = "連不到本機服務。請確認 WireGuard 的 JoyRoute 隧道已開啟，並連上 Wi-Fi 再試。"
        case -4: text = "iPhone 拒絕這個配對檔。它可能已失效，請用電腦重新產生一份。"
        case -5: text = "開發者通道建立失敗。請把 WireGuard 的 JoyRoute 隧道關掉再打開，然後重試。"
        case -6: text = "開發者映像無法使用。請確認網路正常、開發者模式已開啟。"
        case -7: text = "定位模擬服務沒有回應。請重試；仍失敗時重新開機。"
        default: text = "操作失敗。"
        }
        return "\(text)\n\n(\(code)) \(detail)"
    }
}

/// Rust 核心的 Swift 包裝。會阻塞的呼叫都在專用佇列執行。
enum Core {
    private static let queue = DispatchQueue(label: "joyroute.core", qos: .userInitiated)
    static let deviceIP = "10.7.0.1"

    private static func lastError() -> String {
        var buffer = [CChar](repeating: 0, count: 512)
        jr_error(&buffer, buffer.count)
        return String(cString: buffer)
    }

    private static func run(_ body: @escaping () -> Int32) async throws -> Int32 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
            queue.async {
                let code = body()
                if code < 0 {
                    continuation.resume(throwing: CoreError(code: code, detail: lastError()))
                } else {
                    continuation.resume(returning: code)
                }
            }
        }
    }

    private static func pointer(_ raw: UnsafeRawBufferPointer) -> UnsafePointer<UInt8>? {
        raw.bindMemory(to: UInt8.self).baseAddress
    }

    static func checkPairing(_ data: Data) throws {
        let code = data.withUnsafeBytes { jr_check_pairing(pointer($0), data.count) }
        if code < 0 { throw CoreError(code: code, detail: lastError()) }
    }

    static func startLoopback(serverPrivate: Data, clientPublic: Data) throws {
        let code = serverPrivate.withUnsafeBytes { s in
            clientPublic.withUnsafeBytes { c in jr_loopback_start(pointer(s), pointer(c)) }
        }
        if code < 0 { throw CoreError(code: code, detail: lastError()) }
    }

    /// 回傳 false 代表要先掛載開發者映像。
    static func start(pairing: Data, at c: CLLocationCoordinate2D) async throws -> Bool {
        let code = try await run {
            pairing.withUnsafeBytes { jr_start(pointer($0), pairing.count, deviceIP, c.latitude, c.longitude) }
        }
        return code == 0
    }

    static func mount(pairing: Data, files: ImageFiles) async throws {
        _ = try await run {
            pairing.withUnsafeBytes { p in
                files.image.withUnsafeBytes { i in
                    files.trustCache.withUnsafeBytes { t in
                        files.manifest.withUnsafeBytes { m in
                            jr_mount(pointer(p), pairing.count, deviceIP,
                                     pointer(i), files.image.count,
                                     pointer(t), files.trustCache.count,
                                     pointer(m), files.manifest.count)
                        }
                    }
                }
            }
        }
    }

    static func stop() async throws {
        _ = try await run { jr_stop() }
    }

    static func route(_ points: [CLLocationCoordinate2D], speed: Double, repeatMode: RepeatMode, vary: Bool) -> Bool {
        let flat = points.flatMap { [$0.latitude, $0.longitude] }
        return jr_route(flat, points.count, speed, repeatMode.rawValue, vary) == 0
    }

    static func parseGPX(_ data: Data) -> [CLLocationCoordinate2D] {
        data.withUnsafeBytes { raw in
            let total = jr_gpx(pointer(raw), data.count, nil, 0)
            guard total > 0 else { return [] }
            var flat = [Double](repeating: 0, count: total * 2)
            _ = jr_gpx(pointer(raw), data.count, &flat, total)
            return (0..<total).map { CLLocationCoordinate2D(latitude: flat[$0 * 2], longitude: flat[$0 * 2 + 1]) }
        }
    }
}

enum RepeatMode: Int32, CaseIterable, Identifiable {
    case once = 0, loop = 1, pingPong = 2
    var id: Int32 { rawValue }
    var title: String {
        switch self {
        case .once: return "單次"
        case .loop: return "循環"
        case .pingPong: return "來回"
        }
    }
}
