# SideStore 登入修正版（非官方）

官方 SideStore 原始碼加上二十六處修改，供自己側載使用。不是 SideStore 團隊發布的版本，問題請不要回報給他們。

- 基底：[SideStore/SideStore](https://github.com/SideStore/SideStore) `452e5f97796e8feae1725e7b15f4b1b0923c8a08`
- 子模組：SideSign `752d1ef602aa792a432ffa1e71646dc1ecf7363c`、minimuxer `f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb`

## 修改

1. `patches/SideSign.patch`：登入的 `init` 和 `complete` 兩個請求補上 App 名稱（`com.SideStore.SideStore`、`SideStore`）。
2. `patches/SideStore.patch`：Apple 以 -29004 拒絕 anisette 身分時，自動換一個新身分再試，最多 20 個。已經要求過驗證碼的身分不會被丟掉。
3. `patches/SideStore-auto-refresh.patch`：開啟 App 時自動續簽。距離上次續簽滿 24 小時才執行；登入失效時暫停並提示，不會自動登入、重置 anisette 或更動憑證。設定裡的 Background Refresh 關掉後就不會執行。
4. `patches/SideSign-client-info.patch`：Client Info 與 User Agent 預設值改成 Apple 接受的格式，原本的 `macOS;` 會得到 503。
5. `patches/SideStore-features.patch`：第一個分頁改成「功能」，News 移到該頁最下面。各功能點進去才載入、分開存檔、可個別停用；功能開著時 App 閃退，下次開啟會自動停用它。另外，剛開啟 App 還在接通隧道時會先等待並顯示「連線準備中」，不再回報找不到配對檔。
6. `patches/SideStore-joyroute.patch`：把 JoyRoute 併入「功能」頁。Rust 核心（`core/`）做成內嵌的 `JoyRouteCore.framework`，第一次打開模擬定位時才載入。隧道和配對檔與續簽共用，不再使用 51830；模擬進行中不會自動續簽。
7. `patches/SideStore-stocks.patch`：台股記帳（已由第 10 項取代）。持股分短線與長期，記買賣、股利、配股與分割，算均價和損益，可設買賣價位。現價自行輸入；資料只存在手機，可匯出備份。
8. `patches/SideStore-app-update.patch`：App 顯示名稱改為「隨身匣」並換圖示（Bundle ID 不變）。「功能」頁可檢查 GitHub Releases、核對 SHA-256 後交給 My Apps 安裝；不會自動安裝，也不再列出官方 SideStore 的更新。
9. `patches/SideStore-tabs.patch`：iPhone 底部只留「功能」、My Apps、Settings，News、Sources、Browse 改從「功能」頁開啟。
10. `patches/SideStore-stockhost.patch`：台股改成顯示自架監控主機的資料：資產、KD 自動買賣和通知。App 只讀取，計算與下單都在主機；主機網址由使用者在 App 內貼上，只存在手機的鑰匙圈。App 在背景存活時會定期向主機查詢新通知並跳本機通知。
11. `patches/SideStore-stocks-layout.patch`：台股持股列改成名稱獨占一行，不再截斷；主機回應等待時間由 20 秒改為 40 秒。
12. `patches/SideStore-stocks-pages.patch`：台股加上風向、定投和更多（到價提醒、主機狀態）頁，KD 頁加上委託、快金叉與下一步；可用 Face ID 鎖住、隱藏金額，連不到主機時顯示上次的資料。「功能」頁顯示簽章剩餘天數，到期提醒改成中文並提早到兩天前。「求職」先移除。
13. `patches/SideStore-stocks-edits.patch`：台股可修改主機設定。會影響下單的（KD 與定投開關、每檔金額與賣法、買進上限、價差清單）每次要輸入主機的 PIN，送出前顯示「原本 → 改成」；PIN 不儲存，離開頁面就請主機重新上鎖。到價提醒、通知設定、手續費折數和同步庫存不需要 PIN。「看房」先移除。
14. `patches/SideStore-stocks-push.patch`：台股通知可由主機透過 Bark App 推播，隨身匣不用開著。內容用 AES-256 加密，金鑰只在主機和手機；有立即與延遲 10 秒兩種測試。價差清單的修改也帶上 PIN。
15. `patches/SideStore-stocks-fixes.patch`：定投各檔顯示股數與均價；設定 Bark 時切換 App，加密金鑰不再改變，步驟說明改成新版 Bark 的介面。
16. `patches/SideStore-stocks-score.patch`：成績單。自動下單的損益跟同一天改買 0050 比，加上定投的股息預估；都由主機計算，App 只讀取。
17. `patches/SideStore-stocks-check.patch`：KD 健檢。每檔 KD 自動單扣費後的損益、費用占毛利多少、跟 0050 比，以及留／觀察／考慮停的建議；只讀取，不會改到下單。
18. `patches/SideStore-refresh-on-open.patch`：台股解鎖後馬上讀取最新資料（原本 Face ID 剛通過時會漏掉第一次讀取）；續簽提示補上 Wi-Fi。
19. `patches/SideStore-one-tap.patch`：「功能」頁可一鍵續簽、一鍵更新。用行動數據續簽多個 App 時，原本裝好簽章卻沒記下新的到期日，現在會記；續簽失敗或 App 留在背景時，也會把行動數據開回來。模擬定位在沒有 Wi-Fi 時會先短暫關閉行動數據再連線。自動續簽只在 Wi-Fi 下執行。說明文字由 WireGuard 改為 Clash Mi。
20. `patches/SideStore-resume.patch`：模擬定位斷線超過五秒會跳通知，按「恢復」就從原本的位置和路線進度繼續；核心會持續重試至少一小時。可儲存常用地點，路線顯示剩餘距離與時間。User Customizations 拿掉 Anisette 區塊，避免誤按後被登出。
21. `patches/SideStore-fall.patch`：KD 頁的加碼資金試算：所有持股同時跌到各段加碼門檻時，還要投入多少、帳上的錢夠不夠、帳面損益多少。用主機原本就提供的資料在手機上計算，不會改到下單。模擬定位會記住最近用過的 10 個位置。
22. `patches/SideStore-tabs-home.patch`：iPhone 底部改成首頁、資產、KD、定位、更多五個分頁，取代「功能」頁。首頁列出總市值、接近買賣價的股票、模擬定位、最新通知與簽章；金額和通知內容要通過 Face ID 才顯示，App 進背景後重新遮住。資產改成現價、均價、損益的表格。續簽、更新、其他台股頁和 SideStore 原本的五個頁面收進「更多」。每一頁各自防護：某一頁閃退只停用那個功能，可在原頁重新開啟。iPad 和 iOS 16 以下維持 SideStore 原本的分頁，不含個人功能。
23. `patches/SideStore-kd-line.patch`：KD 頁用一條線標出每檔持股在加碼價與賣出價之間的位置，已實現、加碼資金試算、健檢和快低檔金叉改成四個磚塊。個股頁加上同一條線，以及離月線、季線多遠。資產表格改成名稱獨占一行，放大字體時不再截斷。定位頁列出常用和最近的地點，可直接點選。
24. `patches/SideStore-near-death.patch`：持股已經跌破死叉價時，首頁也會列出（原本只列快要跌破的）；KD 頁中沒有位置線的持股，接近加碼價或死叉價時同樣會變色。
25. `patches/SideStore-houses.patch`：更多 → 找房。條件（台中市的區、總價、房數、車位）存在手機上，按查詢後在 App 內的瀏覽器打開樂屋、住商、591、永慶、信義各自的搜尋結果頁。App 不讀取、不儲存頁面內容，只記住使用者設成起始頁的網址。首頁標明金叉時會自動買或只提醒，死叉賣出有自己的圖示。
26. `patches/SideStore-quiet.patch`：省電和首頁。沒在模擬時不再檢查定位狀態，在背景每 2 秒檢查一次；收盤後和休市日每 10 分鐘才讀一次主機，從背景回來會馬上讀；在背景時如果主機已用 Bark 發通知，就不再另外詢問。首頁的損益認得國定假日（`closedDays`，每年要加上新年度的休市日），並顯示定投進度。App 進入背景時一律清掉閃退記號，避免誤判成閃退而停用功能。

## 發佈新版

調高 `.github/workflows/all-in-one.yml` 的 `AIO_BUILD`，並更新 `sidestore/RELEASE_NOTES.md`，推送後編譯成功就會建立公開的 `aio-<版本>` Release。

登入修正的做法參考 [SideInstaller](https://github.com/FrizzleM/SideInstaller) 2.7.1 的公開說明，程式碼是另外寫的。

## 建置

推送到 `all-in-one` 分支時，`.github/workflows/all-in-one.yml` 會先測試自動續簽、功能停用、存檔和台股資料的規則，以及模擬定位核心，再用官方的建置步驟產生未簽署的 IPA，檔名是 `AllInOne-<Mac 機型>`，兩種機型的內容用同一份原始碼。

同一個 workflow 會另外編一份模擬器版，用 `sidestore/screens/` 的假主機和自動點擊把每一頁開過一次；截圖以文字印在建置紀錄裡。這項檢查不會擋住發佈。

## 授權

SideStore 與 SideSign 採 AGPL-3.0，這裡的修改也以 AGPL-3.0 提供。
