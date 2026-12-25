import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var importing = false
    @State private var config: URL?
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("配對檔", value: model.hasPairing ? "已匯入" : "尚未匯入")
                    Button(model.hasPairing ? "更換配對檔" : "匯入配對檔") { importing = true }
                    if model.hasPairing {
                        Button("刪除配對檔", role: .destructive) { confirmDelete = true }
                    }
                } footer: {
                    Text("配對檔等同這支 iPhone 的信任憑證，只存在本機。請勿傳給別人。")
                }

                Section("首次使用") {
                    Text("1. 開啟「設定 → 隱私權與安全性 → 開發者模式」。")
                    Text("2. 匯入配對檔。")
                    Text("3. 設定下方的 WireGuard 隧道並開啟。")
                    Text("4. 連上 Wi-Fi，回地圖選擇位置。")
                }

                Section {
                    LabeledContent("隧道", value: model.vpnUp ? "已連線" : "未連線")
                    Button("1. 在 App Store 取得 WireGuard") {
                        if let url = URL(string: "https://apps.apple.com/app/id1441195209") { openURL(url) }
                    }
                    if let config {
                        ShareLink(item: config) { Text("2. 把設定檔分享到 WireGuard") }
                    }
                    Text("3. 在 WireGuard 開啟「JoyRoute」，再回到這裡。")
                } header: {
                    Text("WireGuard")
                } footer: {
                    Text("隧道只在手機內部運作，要連到自己的開發者服務才用得到。分享選單沒有 WireGuard 時，先「儲存到檔案」，再從 WireGuard 的「＋」匯入。")
                }

                RenewReminderSection()

                Section {
                    Button("清除開發者映像快取") { Storage.deleteImage() }
                } footer: {
                    Text("iOS 更新後若映像無法掛載，清除後會重新下載。")
                }

                Section("注意") {
                    Text("其他 App 可以偵測到模擬定位，並可能依其規定限制帳號。使用完請按「停止」，再關閉 WireGuard。")
                }
            }
            .onAppear {
                do { config = try Loopback.configFile() } catch { model.alert = error.localizedDescription }
            }
            .navigationTitle("設定")
            .toolbar { Button("完成") { dismiss() } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { model.importPairing($0) }
            .confirmationDialog("刪除配對檔？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) { model.deletePairing() }
            }
            .alert("提示", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(model.alert ?? "")
            }
        }
    }
}
