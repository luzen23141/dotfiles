# remote_ts 全開，由 updown 只替清單 IP 加路由

## 決策

設定 `children.company.remote_ts = 0.0.0.0/0`，加上 `charon.install_routes = no`。CHILD_SA 建立時，由 `updown.sh` 把 `hosts` 裡每個 IP 加上 `/32` 路由，指到隧道介面。

## 為什麼不直接把 remote_ts 縮成清單 IP

2026-12-10 第一版就是把 `remote_ts` 填成 15 個公司 IP，讓 strongSwan 自己裝 policy。log 實際紀錄如下：

- 第一次連線成功：`CHILD_SA company{1} established ... TS <虛擬IP>/32 === <15 個公司 IP>/32 ...`（log 第 74 行，實際 IP 略）
- rekey 時被拒：`parsed CREATE_CHILD_SA response 5 [ N(TS_UNACCEPT) ]` → `received TS_UNACCEPTABLE notify, no CHILD_SA built`。之後還連續出現幾十筆。

當時從 log 判斷的原因：第一次連線時，伺服器回的是 `0.0.0.0/0`，strongSwan 在自己這邊把它縮成那 15 個 IP，所以成功。rekey 時 strongSwan 改成直接把 15 個 IP 送給伺服器，伺服器只接受 `0.0.0.0/0`，就被拒了。CHILD_SA 大約每小時 rekey 一次，所以舊設定大約每小時會斷一次。

這是伺服器端的行為，我們改不了。

## 代價

- 分流完全靠路由表。內建 VPN 的同一組設定不能同時連。
- 加主機要重跑 updown，或手動 `route add`。

## 驗證

改成 `0.0.0.0/0` 之後，charon 在 2026-12-10 23:45 重啟，到 2026-12-21 為止，log 裡 `TS_UNACCEPTABLE` 是 0 次。
