import SwiftUI
import UniformTypeIdentifiers

struct PointPanel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let target = model.target {
            Text(String(format: "%.6f, %.6f", target.latitude, target.longitude))
                .font(.callout.monospacedDigit())
        } else {
            Text("點一下地圖選擇位置").foregroundStyle(.secondary)
        }
        Button { Task { await model.moveToTarget() } } label: {
            Label("移到這裡", systemImage: "mappin.and.ellipse").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.target == nil)
    }
}

struct JoystickPanel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SpeedControl()
        if model.isActive {
            JoystickView { bearing, strength in model.joystick(bearing: bearing, strength: strength) }
        } else {
            Text("點一下地圖選擇起點，就會開始模擬").foregroundStyle(.secondary)
        }
    }
}

struct RoutePanel: View {
    @EnvironmentObject private var model: AppModel
    @State private var importing = false
    @State private var naming = false
    @State private var showSaved = false
    @State private var name = ""

    var body: some View {
        HStack {
            Text(model.waypoints.isEmpty ? "點地圖依序加入路線點" : "\(model.waypoints.count) 個點")
                .foregroundStyle(.secondary)
            Spacer()
            Button { _ = model.waypoints.popLast() } label: { Image(systemName: "arrow.uturn.backward") }
                .accessibilityLabel("移除最後一點")
                .disabled(model.waypoints.isEmpty || model.routeRunning)
            Menu {
                Button("沿道路規劃", systemImage: "road.lanes") { Task { await model.followRoads() } }
                    .disabled(model.waypoints.count < 2)
                Button("匯入 GPX", systemImage: "square.and.arrow.down") { importing = true }
                Button("儲存路線", systemImage: "bookmark") { name = ""; naming = true }
                    .disabled(model.waypoints.count < 2)
                Button("我的路線", systemImage: "list.bullet") { showSaved = true }
                Button("清除全部", systemImage: "trash", role: .destructive) { model.waypoints = [] }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("路線選項")
            .disabled(model.routeRunning)
        }
        .font(.title3)
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml, .data]) { model.importGPX($0) }
        .alert("儲存路線", isPresented: $naming) {
            TextField("名稱", text: $name)
            Button("儲存") { model.saveRoute(name: name) }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $showSaved) { SavedRoutesView() }

        SpeedControl()
        HStack {
            Picker("重複", selection: $model.repeatMode) {
                ForEach(RepeatMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle("速度浮動", isOn: $model.vary).toggleStyle(.button)
        }
        .disabled(model.routeRunning)

        if model.routeRunning {
            Button { model.togglePause() } label: {
                Label(model.status.paused ? "繼續" : "暫停", systemImage: model.status.paused ? "play.fill" : "pause.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        } else {
            Button { Task { await model.startRoute() } } label: {
                Label("開始移動", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.waypoints.count < 2)
        }
    }
}

struct SpeedControl: View {
    @EnvironmentObject private var model: AppModel
    private struct Preset: Identifiable {
        let icon: String
        let label: String
        let speed: Double
        var id: String { label }
    }
    private let presets = [
        Preset(icon: "figure.walk", label: "走路", speed: 5),
        Preset(icon: "figure.run", label: "跑步", speed: 10),
        Preset(icon: "bicycle", label: "單車", speed: 20),
        Preset(icon: "car.fill", label: "開車", speed: 50),
    ]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(presets) { preset in
                Button { model.speedKmh = preset.speed } label: { Image(systemName: preset.icon) }
                    .accessibilityLabel(preset.label)
                    .foregroundStyle(model.speedKmh == preset.speed ? Color.accentColor : Color.secondary)
            }
            Slider(value: $model.speedKmh, in: 1...120, step: 1).accessibilityLabel("速度")
            Text("\(Int(model.speedKmh)) km/h").font(.footnote.monospacedDigit()).frame(width: 66, alignment: .trailing)
        }
    }
}

struct SavedRoutesView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.savedRoutes) { route in
                    Button {
                        model.waypoints = route.coordinates
                        dismiss()
                    } label: {
                        LabeledContent(route.name, value: "\(route.points.count) 個點")
                    }
                }
                .onDelete { model.deleteRoutes(at: $0) }
            }
            .overlay {
                if model.savedRoutes.isEmpty {
                    ContentUnavailableView("還沒有儲存的路線", systemImage: "map")
                }
            }
            .navigationTitle("我的路線")
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}
