import MapKit
import SwiftUI

struct MapScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var camera: MapCameraPosition = .region(
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 25.0340, longitude: 121.5645),
                           latitudinalMeters: 1500, longitudinalMeters: 1500))
    @State private var query = ""
    @State private var follow = true
    @State private var showSettings = false

    var body: some View {
        ZStack(alignment: .top) {
            map
            VStack(spacing: 8) {
                searchBar
                statusBadge
            }
            .padding(.horizontal)
        }
        .safeAreaInset(edge: .bottom) { controls }
        .overlay { busyOverlay }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .alert("提示", isPresented: Binding(get: { model.alert != nil && !showSettings },
                                          set: { if !$0 { model.alert = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(model.alert ?? "")
        }
        .onChange(of: model.status.lat) { recenter() }
        .onChange(of: model.status.lon) { recenter() }
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if model.waypoints.count >= 2 {
                    MapPolyline(coordinates: model.waypoints).stroke(.blue, lineWidth: 5)
                }
                if let first = model.waypoints.first {
                    Marker("起點", systemImage: "flag.fill", coordinate: first).tint(.green)
                }
                if model.waypoints.count >= 2, let last = model.waypoints.last {
                    Marker("終點", systemImage: "flag.checkered", coordinate: last).tint(.blue)
                }
                if model.panel == .point, let target = model.target {
                    Marker("目標", systemImage: "mappin", coordinate: target).tint(.red)
                }
                if let position = model.position {
                    Annotation("模擬位置", coordinate: position) {
                        Circle().fill(.orange).frame(width: 20, height: 20)
                            .overlay(Circle().stroke(.white, lineWidth: 3)).shadow(radius: 3)
                    }
                }
            }
            .mapControls { MapScaleView() }
            .onTapGesture { point in
                guard let c = proxy.convert(point, from: .local) else { return }
                if model.panel == .route {
                    if !model.routeRunning { model.waypoints.append(c) }
                } else {
                    model.target = c
                    if model.panel == .joystick && !model.isActive {
                        Task { await model.moveToTarget() }
                    }
                }
            }
        }
    }

    private var searchBar: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜尋地點或輸入座標", text: $query)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { runSearch() }
            Button { follow.toggle() } label: {
                Image(systemName: follow ? "location.fill" : "location")
            }
            .accessibilityLabel(follow ? "停止跟隨位置" : "跟隨位置")
            Button { showSettings = true } label: {
                Image(systemName: model.hasPairing ? "gearshape" : "exclamationmark.triangle.fill")
                    .foregroundStyle(model.hasPairing ? Color.accentColor : Color.orange)
            }
            .accessibilityLabel("設定")
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var statusBadge: some View {
        if let (text, color) = badge {
            Label(text, systemImage: "circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(color)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
        }
    }

    private var badge: (String, Color)? {
        switch model.status.state {
        case 1:
            if model.status.mode == 2 {
                let percent = Int(model.status.progress * 100)
                return (model.status.paused ? "已暫停 \(percent)%" : "路線進行中 \(percent)%", .orange)
            }
            return ("模擬中", .orange)
        case 2: return ("重新連線中…", .yellow)
        case 3: return ("已中斷", .red)
        default: return nil
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Picker("模式", selection: $model.panel) {
                ForEach(Panel.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            switch model.panel {
            case .point: PointPanel()
            case .joystick: JoystickPanel()
            case .route: RoutePanel()
            }

            if model.status.state != 0 {
                Button(role: .destructive) { Task { await model.stop() } } label: {
                    Label("停止並恢復真實定位", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(.regularMaterial)
        .disabled(model.busy != nil)
    }

    @ViewBuilder private var busyOverlay: some View {
        if let busy = model.busy {
            ProgressView(busy).padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func runSearch() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        Task {
            guard let c = await model.search(text) else { return }
            if model.panel == .route { model.waypoints.append(c) } else { model.target = c }
            follow = false
            move(to: c)
        }
    }

    private func recenter() {
        guard follow, let position = model.position else { return }
        move(to: position)
    }

    private func move(to c: CLLocationCoordinate2D) {
        withAnimation { camera = .region(MKCoordinateRegion(center: c, latitudinalMeters: 800, longitudinalMeters: 800)) }
    }
}
