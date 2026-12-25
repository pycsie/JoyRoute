# JoyRoute

在 iPhone 上直接模擬定位與移動的 App。首次設定需要一次電腦，之後只用手機。

- **定點**：點地圖、搜尋地點或輸入座標
- **搖桿**：推多遠走多快，1–120 km/h
- **路線**：點地圖畫線、沿道路規劃、匯入 GPX、單次／循環／來回、暫停、儲存

需求：iOS 17.4 以上。僅限用在自己的裝置，並請遵守各 App 的規定。

> 目前狀態：核心已通過單元測試，App 可在 GitHub Actions 建置；尚未完成實機測試。

## 1. 建置 IPA（不需要 Mac）

1. 建立一個 GitHub repository，把這個資料夾的**所有內容**放進去，包含隱藏的 `.github` 資料夾。
   用電腦最簡單：
   ```
   git init -b main && git add . && git commit -m "JoyRoute"
   git remote add origin <你的 repo 網址>
   git push -u origin main
   ```
2. 推送後會自動建置；也可到 **Actions → Build IPA → Run workflow** 手動執行。
3. 完成後下載 **JoyRoute-ipa**，解壓縮得到 `JoyRoute.ipa`。

私人 repo 的 macOS 建置會消耗較多免費分鐘數，公開 repo 則不計。不要把配對檔放進 repo。

有 Mac 的話：`rustup target add aarch64-apple-ios`，在 `core` 執行
`IPHONEOS_DEPLOYMENT_TARGET=17.4 cargo build --release --target aarch64-apple-ios`，
回到上層執行 `xcodegen generate`，再用 Xcode 開啟 `JoyRoute.xcodeproj`。

## 2. 首次設定（需要電腦一次）

1. 用 SideStore、AltStore 或 Sideloadly 簽署並安裝 `JoyRoute.ipa`。
2. iPhone：設定 → 一般 → VPN 與裝置管理，信任自己的開發者憑證。
3. iPhone：設定 → 隱私權與安全性 → 開發者模式，開啟並重新開機。
4. 電腦：用 [idevice_pair](https://github.com/jkcoxson/idevice_pair) 以 USB 產生 **RPPairing** 配對檔，傳到 iPhone 的「檔案」。
5. JoyRoute：右上角設定 → 匯入配對檔。
6. iPhone：從 App Store 安裝官方 WireGuard。
7. JoyRoute：設定 → 把設定檔分享到 WireGuard，允許加入 VPN 設定，然後開啟「JoyRoute」隧道。

## 3. 日常使用

1. 連上 Wi-Fi，在 WireGuard 開啟「JoyRoute」隧道。
2. 開啟 JoyRoute，選位置並開始。首次及每次重開機後會準備開發者映像，需要網路。
3. 用完按「停止並恢復真實定位」，再關閉 VPN。

免費 Apple ID 的簽章 7 天到期，需要續簽。可在設定頁開啟「續簽提醒」，每 3–5 天通知一次。

## 常見問題

| 訊息 | 處理 |
|---|---|
| 連不到本機服務 | 確認 WireGuard 隧道已開啟、設定頁顯示「已連線」，並改用 Wi-Fi 啟動 |
| iPhone 拒絕配對檔 | 重新產生 RPPairing 檔（iOS 更新後可能需要） |
| 開發者映像無法使用 | 開啟開發者模式；設定裡清除映像快取後重試 |
| 停止後位置仍不對 | 重新開機即可清除模擬 |

## 運作方式

LocalDevVPN 已於 2026 年 12 月從 App Store 下架，因此改用官方 WireGuard：JoyRoute 在 127.0.0.1:51830 扮演
WireGuard 對端，把送往 10.7.0.1 的封包對調位址後送回，等於讓 iPhone 連到自己。金鑰在每支手機上各自產生。
重新安裝 App 會換新金鑰，需要重新匯入 WireGuard 設定檔；已安裝 LocalDevVPN 的手機也可以繼續使用它。

App 透過這條隧道建立開發者通道，再呼叫 Xcode 也在使用的
LocationSimulation 服務。座標與配對檔不會上傳；地點搜尋與道路規劃使用 Apple 地圖。
開發者映像下載自 [doronz88/DeveloperDiskImage](https://github.com/doronz88/DeveloperDiskImage)，
掛載時由 Apple 伺服器簽署。

其他 App 可以偵測到模擬定位，本 App 不會隱藏這件事。

## 授權

MIT。使用 [idevice](https://github.com/jkcoxson/idevice)（MIT）與 [boringtun](https://github.com/cloudflare/boringtun)（BSD-3-Clause）。
