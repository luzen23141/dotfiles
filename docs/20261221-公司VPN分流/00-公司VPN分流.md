# 公司 VPN 分流

Status: 已上線 2026-12-10（看門狗 2026-12-21）

公司 IKEv2 VPN（用戶端憑證認證）原本用 macOS 內建 VPN 連線，會把全部流量拉進公司隧道。現在改用 Homebrew strongSwan 連線，只有指定的公司主機走 VPN，其他流量直連。

操作手冊、檔案對照表、安裝步驟見 [`company-vpn/README.md`](../../company-vpn/README.md)，本檔只記需求、設計和決策。

## 需求

- 只有 hosts 清單裡的主機走 VPN，一般上網、視訊會議、下載都不經過公司出口。
- 開機自動連線；休眠喚醒、換網路之後要自己恢復，不用手動重連。
- 新增主機只要改一個清單檔。
- 能看出流量走了哪些主機、哪些 port（`vpn-traffic`）。
- 腳本放 dotfiles（git），機密放 iCloud。換電腦時 `backup.sh restore` 加 `install.sh` 就能還原。

## 前提

- 公司服務都在公網 IP 上，靠「VPN 出口 IP 白名單」擋，沒有內網網段。所以分流只能用目的 IP 的 `/32` 路由，不能寫網域或萬用字元。
- 伺服器推的是全通道：TS `0.0.0.0/0`，虛擬 IP 從伺服器的位址池分配。
- dotfiles 在 GitHub 上是 public，所以伺服器 IP、hosts 清單、憑證不能進 git。

## 設計

```mermaid
flowchart LR
  launchd -->|常駐| charon
  charon -->|CHILD_SA up/down| updown[updown.sh]
  updown -->|hosts 每個 IP 加/刪 /32 路由到 utunN| route[路由表]
  updown --> pf[pf.sh：計數規則]
  launchd -->|每 60s| watchdog[watchdog.sh]
  watchdog -->|沒有 INSTALLED CHILD_SA| charon
  launchd -->|每 60s| rec[traffic-rec.sh] --> log[traffic.log]
```

- CHILD_SA 協商成 `0.0.0.0/0`，並設 `install_routes = no`，所以 charon 不會動路由表。原因見 [01](01-remote_ts全開由updown只替清單IP加路由.md)。
- IPsec policy 比對的是來源 IP 等於虛擬 IP 的封包。只有走 utun 路由的連線來源會是虛擬 IP；其他連線從 `en0` 出去，不符合 policy，直接繞過隧道。
- `port = 0`、`port_nat_t = 0`：charon 用隨機來源 port，不跟 macOS 內建 VPN 搶 500/4500。
- 停用 `osx-attr` plugin：不讓 charon 改系統 DNS，伺服器推的 DNS 在分流情境用不到。

## 自動恢復

charon 本身會從 DPD 逾時恢復（`giving up after 5 retransmits` 之後 `dpd_action = restart`）。但實測有兩種狀況會卡住，而且不會自己恢復：

| 狀況 | log 特徵 | 為什麼卡住 | 發生時間 |
|---|---|---|---|
| 休眠喚醒後換了網路，MOBIKE 找不到可用路徑 | `giving up after 10 path probings` | IKE_SA 被刪除，但這條路徑不會觸發 `dpd_action` 或 `close_action` | 2026-12-17、2026-12-18（斷了 3 天） |
| IKE_AUTH 時 CHILD_SA 被拒 | `no acceptable traffic selectors found` → `keeping IKE_SA` | IKE_SA 還在，DPD 一直正常，所以不會 restart，但沒有 CHILD_SA，updown 也不會跑 | 2026-12-17（一次，原因不明，log 等級看不到 TS 內容） |

`watchdog.sh` 由 launchd 每 60 秒執行一次：`swanctl --list-sas` 裡沒有 `INSTALLED`，也沒有 `CONNECTING`，就執行 `swanctl --initiate --child company`。每次觸發都記一行到 `/var/log/company-vpn-watchdog.log`。

- 不採用 `close_ike_on_child_failure = yes`：只處理得了第二種狀況。而且 IKE_SA 被關掉後，文件沒寫會不會依 `keyingtries` 重連，可能只是把「卡住」變成「斷線」。
- 不採用 `mobike = no`：只處理得了第一種狀況，而且每次換網路都要等 DPD 逾時（約 3 分鐘）才會重連。
- 不採用 `start_action = trap`：TS 是 `0.0.0.0/0`，trap policy 會攔下全部流量。

## 檔案配置

| 位置 | 內容 | 備份 |
|---|---|---|
| `~/dotfiles/company-vpn/` | 腳本、launchd plist 範本、`strongswan.conf`、`install.sh`、README | git |
| `~/dotfiles/bin/vpn-traffic` | 流量查詢 CLI | git |
| `~/.config/company-vpn/` | `company.conf`、`hosts`、憑證與私鑰、`traffic.log` | iCloud（`backup.json` 的 `company-vpn` 項目） |

- strongSwan 讀取的路徑一律用 symlink 指向上面兩處。`/Library/LaunchDaemons` 例外，因為 launchd 要求檔案由 root 擁有，所以放複本，由 `install.sh` 比對內容後才更新。
- 以 root 執行的腳本從自身路徑推導出 `~/.config/company-vpn`，所以不寫死使用者名稱。代價是 dotfiles 一定要放在 `~/dotfiles`。

## 已知限制

- hosts 只能寫 IP。Cloudflare 上的網域 IP 是共用的，而且可能會變；變了之後要重查，再更新 hosts。
- 剛喚醒或剛換網路時，最多約 1 分鐘（看門狗週期）連不到公司主機。
- 路由已經走 utun 卻還是連不上，代表是該服務的白名單沒加 VPN 出口 IP，不是這套設定的問題。
- 用戶端憑證有效期到 2027-01-02，之後要跟公司換新的描述檔。
