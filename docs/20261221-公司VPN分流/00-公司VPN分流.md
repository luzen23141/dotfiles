# 公司 VPN 分流

Status: 已上線 2026-12-10（2026-12-21 加看門狗、搬進 dotfiles）

公司 IKEv2 VPN 原本用 macOS 內建 VPN 連線。現在改用 Homebrew strongSwan，只有清單裡的公司主機走 VPN，其他流量直連。

操作手冊、檔案對照表、安裝步驟見 [`company-vpn/README.md`](../../company-vpn/README.md)；本檔記錄需求、為什麼這樣做、不要做什麼。

本檔的事實來源只有三種：當時對話中使用者的原話、`/var/log/company-vpn.log` 和系統狀態的實際查證、當時的實測結果。推測一律標「推測」。

## 需求（使用者原話整理）

- 2026-12-09：只讓「特定 domain 或特定 IP」走公司 VPN，用來處理公司專案。要涵蓋 ssh 到 server、DB、Redis、etcd、MQ、Go 程式呼叫三方、瀏覽器，以及 git（包含自架的 gitea、gitlab）。
- 2026-12-10：要有地方看「哪些網域或 IP:port 走了 VPN，各自流量多少」；要有背景程式記錄總量，並且像 strongSwan 一樣放進 launchd 常駐。
- 2026-12-21：休眠幾天後 VPN 斷了沒恢復，要找出原因並避免再發生。
- 2026-12-21：相關腳本和設定盡量放進 `~/dotfiles`，要有 README。有隱私的部分（伺服器、hosts 這類公司資料）照現有的 iCloud 備份腳本存到 iCloud，沒有隱私問題的放 git，讓所有東西都有地方備份。

## 查證過的前提

- 內建 VPN 連上時，伺服器推的是全部流量：路由表有 `default → ipsec`，連 1.1.1.1、8.8.8.8 都走 VPN。這就是要分流的原因（2026-12-09 路由表）。
- 公司服務都在公網 IP 上，靠「VPN 出口 IP 白名單」擋，路由表裡沒有任何內網段（2026-12-09）。所以分流用目的 IP 的 `/32` 路由就夠，不需要 `/etc/resolver` 內部 DNS。
- 認證方式是用戶端憑證（CN 就是 IKE ID），不是帳密。系統裡另一組 EAP 帳密的 IKEv2 是 Surfshark。
- 可用的 p12 是公司給的 `.mobileconfig` 裡內嵌的那份，密碼在描述檔的 Password 欄位。同資料夾那個獨立的 `.p12` 用這組密碼解不開。
- 用戶端憑證因資安規定定期更換，週期依公司政策而定（2026-12-21 時是每月一次），到期由公司發新的 `.mobileconfig`。目前這張 `notAfter=Jan 2 08:38:45 2027 GMT`（2026-12-21 用 `openssl x509 -enddate` 查證）。換憑證的步驟見 README「換憑證」，已用原始描述檔跑過一次，解出來的檔案跟現用的完全相同。

## 做法和原因

### 為什麼不用 Docker 加 SOCKS proxy

使用者一開始問的是「用 docker 或 process 連 VPN，再依 domain／IP 當 proxy」。最後選了 macOS 上的 strongSwan process 做 L3 分流，原因是：

- Redis Sentinel、Kafka、etcd 會回傳另一個位址讓 client 直連，這條連線不經過 proxy。公司的 Redis 就是 sentinel 架構。
- ssh、git、瀏覽器在 SOCKS 下雖然能用，但每個工具都要各自設定。L3 路由一次全包，app 端不用任何 proxy 設定。

### 分流機制

- CHILD_SA 協商成 `remote_ts = 0.0.0.0/0`，並設 `install_routes = no`，charon 不動路由表。`updown.sh` 在 CHILD_SA up 時，替 `hosts` 每個 IP 加 `/32` 路由到隧道介面，down 時刪掉。為什麼不直接把 `remote_ts` 縮成清單 IP，見 [01](01-remote_ts全開由updown只替清單IP加路由.md)。
- 沒走 utun 路由的連線，來源 IP 不是虛擬 IP，不符合 IPsec policy，所以不會進隧道。實測（2026-12-11、12-21）：一般上網的出口 IP 是自己的 IP，名單內的主機出口走 VPN。
- `port = 0`、`port_nat_t = 0`：2026-12-10 初次測試時，內建 VPN 還連著，佔住 UDP 500/4500，charon 拿不到 IPv4 socket。改用隨機本機 port 之後就不會撞。
- 停用 `osx-attr` plugin：伺服器在 IKE_AUTH 會推 DNS，`osx-attr` 會把它寫進系統 DNS。分流情境用不到公司 DNS，所以關掉。log 裡的 `handling INTERNAL_IP4_DNS attribute failed` 就是這個造成的，屬於正常現象。
- `esp_proposals` 不含 `default`：描述檔沒開 PFS（2026-12-10 的判斷）。

### 流量統計

- 2026-12-10 使用者回報：只看 nettop 的話，ssh 到 dev 和 git 指令的流量統計不到，因為短連線結束後 socket 就消失了。所以改用 pf 計數：`pf.sh` 把 hosts 轉成只計數、不阻擋的規則，放在 anchor `com.apple/company-vpn`（不用改 `/etc/pf.conf`）。
- `traffic-rec.sh` 由 launchd 每 60 秒把計數差值寫進 `traffic.log`，保留 7 天。`vpn-traffic` 預設顯示 pf 計數；`-p <區間>` 查過去的紀錄；`-l` 看目前開著的連線。

### 自動恢復：看門狗

2026-12-17、12-18 兩次出現 VPN 斷掉後不會自己恢復，從 log 查到的狀況是：

| 狀況 | log 原文 | 為什麼不會自己恢復 | 發生 |
|---|---|---|---|
| 休眠喚醒後換了網路，MOBIKE 試探新路徑失敗 | `giving up after 10 path probings` | IKE_SA 被刪除後，charon 沒有發起重連。之後的 `vici initiate` 都是手動執行的 | 2026-12-17；2026-12-18 22:05（log 最後一行），到 12-21 都沒恢復 |
| IKE_AUTH 時 CHILD_SA 被拒 | `no acceptable traffic selectors found` → `failed to establish CHILD_SA, keeping IKE_SA` | IKE_SA 還在，DPD 一直有回應，所以不會觸發 `dpd_action = restart`。沒有 CHILD_SA，updown 也不會跑，路由全沒加 | 2026-12-17，只有這一次。伺服器為什麼回不相符的 TS 不清楚，因為預設 log 等級看不到 TS 內容 |

DPD 逾時這條路徑（`giving up after 5 retransmits`）charon 會自己重連，log 裡有幾十次都成功。

`watchdog.sh` 由 launchd 每 60 秒執行：`swanctl --list-sas --ike company` 沒有 `INSTALLED`，也沒有 `CONNECTING`，就執行 `swanctl --initiate --child company --timeout 30`，每次觸發在 `/var/log/company-vpn-watchdog.log` 記一行。2026-12-21 13:41:50 第一次實際觸發，成功把斷了 3 天的連線接回來。

- 不採用 `close_ike_on_child_failure = yes`：它只管得到第二種狀況。而且 IKE_SA 被關掉之後，官方文件沒寫會不會依 `keyingtries` 重連，可能只是把「卡住」變成「斷線」。
- 不採用 `mobike = no`：它只管得到第一種狀況，換網路時要等 DPD 逾時才會重連（推測要好幾分鐘）。
- 不採用 `start_action = trap`：TS 是 `0.0.0.0/0`，trap policy 會攔下全部流量。

### 檔案放哪：dotfiles 加 iCloud

- `~/dotfiles` 在 GitHub 上是 public（2026-12-21 用 `gh repo view` 查到是 `PUBLIC`）。伺服器 IP、hosts 清單（公司主機 IP 和網域）、憑證和私鑰都不能進 git。
- git：`company-vpn/` 裡的腳本、launchd plist 範本、`strongswan.conf`、`install.sh`、README，加上 `bin/vpn-traffic`。
- iCloud：`~/.config/company-vpn/`，放 `company.conf`、`hosts`、憑證、私鑰、`traffic.log`。由 iCloud 上 `backup.json` 的 `company-vpn` 項目（type `file`）透過 `bin/backup.sh` 備份和還原。
- strongSwan 讀取的路徑都用 symlink 指到上面兩處。`/Library/LaunchDaemons` 例外，launchd 要求 root 擁有，所以放複本，由 `install.sh` 比對內容後更新。
- root 執行的腳本從自身路徑（`${0%/dotfiles/*}`）推導 `~/.config/company-vpn`，不寫死使用者名稱。代價是 dotfiles 必須放在 `~/dotfiles`，`install.sh` 會檢查。

## 不要做

- 不要把 `remote_ts` 縮成清單 IP（見 [01](01-remote_ts全開由updown只替清單IP加路由.md)）。
- 不要同時連內建 VPN 的同一組公司 VPN：它會把全部流量拉進隧道，還會佔 500/4500。
- 不要把伺服器 IP、hosts、憑證、私鑰放進 dotfiles 的 git。
- 新增主機時，只執行 `swanctl -i` 會出現 `existing duplicate`（舊的 CHILD_SA 還在），要先 `-t` 再 `-i`。
- 出現 `AUTHENTICATION_FAILED` 時，不要先懷疑帳密。認證是憑證，先查憑證是否到期。
- 給同事的安裝文件只是一次性的初始版，已經刪掉了，使用者不再維護，不用再建議同步或更新。

## 已知限制

- hosts 只能寫 IP，不能寫網域或 `*.<公司網域>` 這類萬用字元，因為分流是路由，看不到網域。Cloudflare 上的網域，IP 是共用的而且可能會變，失效時要重查。
- 新增 hosts 之後要重跑 updown（`sudo swanctl -t -c company && sudo swanctl -i -c company`），會斷幾秒。不想斷線可以先手動 `route add`。
- 剛喚醒或剛換網路時，最多要等一個看門狗週期（60 秒）才會恢復。
- 路由已經走 utun 卻還是連不上，代表是該服務的白名單沒加 VPN 出口 IP，這套設定處理不了。
- 這些腳本以 root 執行，但放在使用者可寫的目錄（`~/dotfiles`、`/opt/homebrew`），能改這些目錄的程式等於能拿到 root。
