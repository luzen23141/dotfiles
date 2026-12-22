# company-vpn

公司 IKEv2 VPN 的 split tunnel：用 Homebrew strongSwan 取代 macOS 內建 VPN，只有 hosts 清單裡的 IP 走隧道，其他流量照常直連。

需求、設計取捨、踩過的坑：[`docs/20261221-公司VPN分流/`](../docs/20261221-公司VPN分流/00-公司VPN分流.md)。

## 檔案放哪

本 repo 是公開的，所以機密不放這裡。

| 位置 | 內容 | 備份 |
|---|---|---|
| `~/dotfiles/company-vpn/`（本目錄） | 腳本、launchd plist、`strongswan.conf`、`install.sh` | git |
| `~/dotfiles/bin/vpn-traffic` | 流量查詢 CLI | git |
| `~/.config/company-vpn/` | `company.conf`（伺服器 IP、憑證 ID）、`hosts`、用戶端憑證與私鑰、CA、`traffic.log` | iCloud（`backup.json` 的 `company-vpn` 項目） |

`install.sh` 把它們接到 strongSwan 讀取的位置：

| 系統路徑 | 指向 |
|---|---|
| `/opt/homebrew/etc/strongswan.d/company-vpn.conf` | symlink → `strongswan.conf` |
| `/opt/homebrew/etc/swanctl/conf.d/company.conf` | symlink → `~/.config/company-vpn/company.conf` |
| `/opt/homebrew/etc/swanctl/{x509,private,x509ca}/company-*` | symlink → `~/.config/company-vpn/{client.pem,client.key,ca.pem}` |
| `/Library/LaunchDaemons/com.company.vpn*.plist` | 由 `launchd/` 產生的複本（launchd 要求 root 擁有，不能用 symlink） |

| 檔案 | 作用 |
|---|---|
| `strongswan.conf` | charon 全域設定：`install_routes = no`、`port = 0`（不跟內建 VPN 搶 500/4500）、啟動時 `swanctl --load-all` |
| `updown.sh` | CHILD_SA 建立／拆除時，替 `hosts` 每個 IP 加／刪 `/32` 路由到隧道介面，再呼叫 `pf.sh` |
| `pf.sh` | 把 `hosts` 轉成 pf 計數規則（anchor `com.apple/company-vpn`，只計數不擋） |
| `traffic-rec.sh` | launchd 每 60 秒把 pf 計數差值寫進 `traffic.log`（保留 7 天） |
| `watchdog.sh` | launchd 每 60 秒檢查，沒有 `INSTALLED` 的 CHILD_SA 就重新 initiate |
| `launchd/` | `com.company.vpn`（charon 常駐）、`-traffic`、`-watchdog`；`__HOME__` 由 install 替換 |

root 執行的腳本從自身路徑推導 `~/.config/company-vpn`，所以本目錄一定要在 `~/dotfiles/company-vpn`。

## 安裝（新電腦）

1. `brew install strongswan`（已在 `Brewfile`）
2. `bash ~/dotfiles/bin/backup.sh restore company-vpn`：從 iCloud 還原 `~/.config/company-vpn`
3. `bash ~/dotfiles/company-vpn/install.sh`
4. macOS 內建 VPN 裡同一組公司 VPN 保持斷線，不要兩條同時連

改了本目錄或 `company.conf` 之後，重跑 `install.sh` 即可；沒變的 plist 不會重載。

## 日常

| 要做的事 | 指令 |
|---|---|
| 新增要走 VPN 的主機 | `dig +short <domain> @1.1.1.1` 查出 IP，加一行到 `~/.config/company-vpn/hosts`，再執行 `sudo swanctl -t -c company && sudo swanctl -i -c company`（會斷幾秒） |
| 不斷線先補一條路由 | `sudo route -n add -host <IP> -interface utunN`（重連後依 hosts 重新套用） |
| 狀態 | `sudo swanctl --list-sas`；`route -n get <IP> \| grep interface` 應為 `utunN` |
| 日誌 | `/var/log/company-vpn.log`（charon）、`/var/log/company-vpn-watchdog.log`（每次自動重連記一行） |
| 流量 | `sudo vpn-traffic`（pf 計數）、`vpn-traffic -p 1h`（過去 1 小時）、`vpn-traffic -l`（目前連線） |
| 備份機密到 iCloud | `bash ~/dotfiles/bin/backup.sh backup company-vpn` |

hosts 每行是 `IP  註解`，`name:port[/port]` 形式的 token 會變成分 port 的流量計數。只能寫 IP，不能寫網域或萬用字元；Cloudflare 上的網域 IP 是共用的，而且會變，失效時要重查。

## 換憑證（用戶端憑證 2027-01-02 到期）

向公司拿新的 `.mobileconfig`。p12 要用描述檔**內嵌**的那份，密碼在同一個 payload 的 `Password` 欄位；描述檔旁邊獨立的 `.p12` 用這組密碼解不開。下面是 2026-12-10 實際用過的做法（當時的描述檔沒有簽章，`plistlib` 可以直接讀）：

```bash
cd ~/.config/company-vpn
P=$(python3 - "/path/to/新的.mobileconfig" <<'EOF'
import plistlib, sys
p = plistlib.load(open(sys.argv[1], 'rb'))
for c in p['PayloadContent']:
    if c['PayloadType'].endswith('pkcs12'):
        open('client.p12', 'wb').write(c['PayloadContent']); print(c['Password'])
    elif c['PayloadType'].endswith('root'):
        open('ca.der', 'wb').write(c['PayloadContent'])
EOF
)
for o in "" -legacy; do
  openssl pkcs12 $o -in client.p12 -passin pass:"$P" -nokeys -clcerts -out client.pem 2>/dev/null &&
  openssl pkcs12 $o -in client.p12 -passin pass:"$P" -nocerts -nodes -out client.key 2>/dev/null && break
done
openssl x509 -inform der -in ca.der -out ca.pem; chmod 600 client.* ca.*
openssl x509 -in client.pem -noout -subject -enddate   # CN 要跟 company.conf 的 local.id 一致
sudo swanctl --load-creds && sudo swanctl -t -c company && sudo swanctl -i -c company
bash ~/dotfiles/bin/backup.sh backup company-vpn
```

strongSwan 讀的憑證路徑是 symlink，指向這個資料夾，所以只要覆蓋這裡的檔案，不用重跑 `install.sh`。

## 地雷

- **`remote_ts` 必須是 `0.0.0.0/0`**：縮小成清單 IP 的話，初次連線成功，但約 1 小時後 CHILD_SA rekey 時，伺服器會回 `TS_UNACCEPTABLE`。所以改由 `install_routes = no` 加 `updown.sh` 做分流。
- **charon 有兩種卡死不會自己恢復**，由 `watchdog.sh` 處理：
  - 休眠喚醒換了網路，MOBIKE path probing 失敗（`giving up after 10 path probings`），IKE_SA 被刪掉後不會重連。
  - IKE_AUTH 時 CHILD_SA 被拒（`no acceptable traffic selectors found`），IKE_SA 保留但沒有 CHILD_SA，DPD 一直正常，不會觸發 restart。
- 只跑 `swanctl -i` 出現 `existing duplicate`，代表舊的 CHILD_SA 還在，要先 `-t` 再 `-i`。
- 認證是用戶端憑證，不是帳密。`AUTHENTICATION_FAILED` 先查憑證到期：`openssl x509 -in ~/.config/company-vpn/client.pem -noout -enddate`。
- `handling INTERNAL_IP4_DNS attribute failed` 是正常的，split tunnel 不用伺服器推的 DNS。
- 路由已經走 utun 但還是連不上，是該服務沒把 VPN 出口 IP 加進白名單。
- 這些腳本以 root 執行，但放在使用者可寫的目錄（跟 Homebrew 本身一樣）。能改 `~/dotfiles` 的程式等於能拿到 root。
