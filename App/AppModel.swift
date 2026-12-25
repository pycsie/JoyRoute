import CoreLocation
import Foundation
import MapKit

enum Panel: String, CaseIterable, Identifiable {
    case point = "定點", joystick = "搖桿", route = "路線"
    var id: String { rawValue }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var panel: Panel = .point
    @Published var target: CLLocationCoordinate2D?
    @Published var waypoints: [CLLocationCoordinate2D] = []
    @Published var savedRoutes: [SavedRoute] = Storage.loadRoutes()
    @Published var status = jr_status()
    @Published var busy: String?
    @Published var alert: String?
    @Published var vpnUp = false
    @Published var hasPairing = Storage.pairing != nil

    @Published var speedKmh: Double {
        didSet {
            UserDefaults.standard.set(speedKmh, forKey: "speed")
            if status.mode == 2 { _ = jr_route_speed(speedKmh / 3.6) }
        }
    }
    @Published var repeatMode: RepeatMode = .once
    @Published var vary = true

    private let keepAlive = KeepAlive()
    private var timer: Timer?

    init() {
        let saved = UserDefaults.standard.double(forKey: "speed")
        speedKmh = saved > 0 ? saved : 5
        do { try Loopback.start() } catch { alert = error.localizedDescription }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    var isActive: Bool { status.state == 1 || status.state == 2 }
    var position: CLLocationCoordinate2D? {
        status.state == 0 ? nil : CLLocationCoordinate2D(latitude: status.lat, longitude: status.lon)
    }
    var routeRunning: Bool { isActive && status.mode == 2 }

    private func poll() {
        let up = jr_loopback_connected()
        if up != vpnUp { vpnUp = up }
        guard busy == nil else { return }
        let previous = status.state
        status = jr_status()
        if status.state == 3 && previous != 3 {
            keepAlive.stop()
            alert = "連線已中斷，定位可能已恢復成真實位置。請確認 WireGuard 後重新開始。"
        }
    }

    // MARK: 模擬控制

    /// 尚未啟動時先建立連線，已啟動則直接沿用。
    private func ensureStarted(at c: CLLocationCoordinate2D) async -> Bool {
        if isActive { return true }
        guard busy == nil else { return false }
        guard let pairing = Storage.pairing else {
            alert = "請先到右上角的設定匯入配對檔。"
            return false
        }
        busy = "連線中…"
        defer {
            busy = nil
            status = jr_status()
        }
        do {
            if try await !Core.start(pairing: pairing, at: c) {
                busy = "準備開發者映像（首次需下載）…"
                let files = try await Storage.imageFiles()
                busy = "掛載開發者映像…"
                try await Core.mount(pairing: pairing, files: files)
                busy = "連線中…"
                guard try await Core.start(pairing: pairing, at: c) else {
                    alert = "開發者映像掛載後仍無法使用，請重新開機再試。"
                    return false
                }
            }
            keepAlive.start()
            return true
        } catch {
            alert = error.localizedDescription
            return false
        }
    }

    func moveToTarget() async {
        guard let target else { return }
        if isActive {
            _ = jr_teleport(target.latitude, target.longitude)
        } else {
            _ = await ensureStarted(at: target)
        }
        status = jr_status()
    }

    func startRoute() async {
        guard waypoints.count >= 2, await ensureStarted(at: waypoints[0]) else { return }
        if !Core.route(waypoints, speed: speedKmh / 3.6, repeatMode: repeatMode, vary: vary) {
            alert = "路線無效，請至少加入兩個不同的點。"
        }
        status = jr_status()
    }

    func togglePause() {
        _ = jr_pause(!status.paused)
        status = jr_status()
    }

    /// strength 為 0...1；放開搖桿時傳 0。
    func joystick(bearing: Double, strength: Double) {
        guard isActive else { return }
        _ = jr_joystick(bearing, strength * speedKmh / 3.6)
    }

    func stop() async {
        guard busy == nil else { return }
        busy = "恢復真實定位…"
        do {
            try await Core.stop()
        } catch {
            alert = "無法確認是否已恢復真實定位。請開啟地圖檢查；若仍是模擬位置，請重新開機。"
        }
        keepAlive.stop()
        busy = nil
        status = jr_status()
    }

    // MARK: 配對檔與路線

    private func readFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    func importPairing(_ result: Result<URL, Error>) {
        do {
            let data = try readFile(result.get())
            try Core.checkPairing(data)
            try Storage.savePairing(data)
            hasPairing = true
        } catch {
            alert = error.localizedDescription
        }
    }

    func deletePairing() {
        Storage.deletePairing()
        hasPairing = false
    }

    func importGPX(_ result: Result<URL, Error>) {
        do {
            let points = Core.parseGPX(try readFile(result.get()))
            guard points.count >= 2 else {
                alert = "這個 GPX 檔裡找不到可用的路線。"
                return
            }
            waypoints = points
        } catch {
            alert = error.localizedDescription
        }
    }

    func saveRoute(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        savedRoutes.append(SavedRoute(name: trimmed.isEmpty ? "未命名路線" : trimmed,
                                      points: waypoints.map { [$0.latitude, $0.longitude] }))
        persistRoutes()
    }

    func deleteRoutes(at offsets: IndexSet) {
        savedRoutes.remove(atOffsets: offsets)
        persistRoutes()
    }

    private func persistRoutes() {
        do { try Storage.saveRoutes(savedRoutes) } catch { alert = error.localizedDescription }
    }

    /// 用 Apple 地圖的步行路線，把目前各點改成沿道路行走。
    func followRoads() async {
        guard busy == nil, waypoints.count >= 2 else { return }
        guard waypoints.count <= 25 else {
            alert = "沿道路規劃最多支援 25 個點。"
            return
        }
        busy = "規劃道路…"
        defer { busy = nil }
        var result: [CLLocationCoordinate2D] = []
        do {
            for (from, to) in zip(waypoints, waypoints.dropFirst()) {
                let request = MKDirections.Request()
                request.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
                request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to))
                request.transportType = .walking
                guard let line = try await MKDirections(request: request).calculate().routes.first?.polyline else {
                    throw MKError(.directionsNotFound)
                }
                var part = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: line.pointCount)
                line.getCoordinates(&part, range: NSRange(location: 0, length: line.pointCount))
                result += part
            }
            waypoints = result
        } catch {
            alert = "找不到完整的步行路線，已保留原本的直線路線。"
        }
    }

    /// 搜尋地點；也接受「25.0340, 121.5645」這種座標。
    func search(_ text: String) async -> CLLocationCoordinate2D? {
        let parts = text.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " }).compactMap { Double(String($0)) }
        if parts.count == 2 {
            let c = CLLocationCoordinate2D(latitude: parts[0], longitude: parts[1])
            if CLLocationCoordinate2DIsValid(c) { return c }
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            alert = "找不到「\(text)」。"
            return nil
        }
        return item.placemark.coordinate
    }
}
