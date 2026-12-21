# remote_ts 全開，由 updown 只替清單 IP 加路由

## 決策

`children.company.remote_ts = 0.0.0.0/0`，再搭配 `charon.install_routes = no`。CHILD_SA 建立時，由 `updown.sh` 把 `hosts` 裡每個 IP 加上 `/32` 路由，指向隧道介面。

## 為什麼不直接把 remote_ts 縮小成清單 IP

直覺的做法是把 `remote_ts` 設成清單裡的 IP，讓 strongSwan 自己裝 policy 和路由。2026-12-10 實測過：

- 第一次連線成功，伺服器接受縮小過的 TS，回應裡是 `TSr` 的子集。
- 大約 1 小時後 CHILD_SA rekey，伺服器對同一份 TS 清單回 `TS_UNACCEPTABLE`。rekey 失敗、CHILD_SA 被拆掉，分流就整個斷掉。log 裡連續出現幾十筆 `received TS_UNACCEPTABLE notify, no CHILD_SA built`。

伺服器在初次 IKE_AUTH 時會窄化 TS，rekey 時卻只接受跟它設定完全相同的 TS。這是伺服器端的行為，我們改不了。從憑證格式（`O=IKEv2 VPN`）推測，伺服器是 hwdsl2 setup-ipsec-vpn 架的 Libreswan，但沒有證實。

## 代價

- 加主機要重跑 updown（先 `swanctl -t`、再 `-i`，會斷幾秒），或是手動 `route add`。如果改的是 `remote_ts`，就要重新協商。
- 分流完全靠路由表。如果別的程式（例如 macOS 內建 VPN）同時加了衝突的路由，會互相影響，所以內建 VPN 的同一組設定要保持斷線。

改成 `0.0.0.0/0` 之後，`TS_UNACCEPTABLE` 一次都沒再出現：2026-12-10 到 12-21 之間，建立過的 CHILD_SA 編號超過 150 個，包含 rekey 和重連。
