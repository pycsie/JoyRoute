# SideStore 登入修正版（非官方）

官方 SideStore 原始碼加上兩處修改，供自己側載使用。不是 SideStore 團隊發布的版本，問題請不要回報給他們。

- 基底：[SideStore/SideStore](https://github.com/SideStore/SideStore) `452e5f97796e8feae1725e7b15f4b1b0923c8a08`
- 子模組：SideSign `752d1ef602aa792a432ffa1e71646dc1ecf7363c`、minimuxer `f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb`

## 修改

1. `patches/SideSign.patch`：登入的 `init` 和 `complete` 兩個請求補上 App 名稱（`com.SideStore.SideStore`、`SideStore`）。
2. `patches/SideStore.patch`：Apple 以 -29004 拒絕 anisette 身分時，自動換一個新身分再試，最多 20 個。已經要求過驗證碼的身分不會被丟掉。

做法參考 [SideInstaller](https://github.com/FrizzleM/SideInstaller) 2.7.1 的公開說明，程式碼是另外寫的。

## 建置

推送到 `sidestore-login` 分支時，`.github/workflows/sidestore.yml` 會用官方的建置步驟產生未簽署的 IPA，檔名是 `SideStore-login-<Mac 機型>`，兩種機型的內容用同一份原始碼。

## 授權

SideStore 與 SideSign 採 AGPL-3.0，這裡的修改也以 AGPL-3.0 提供。
