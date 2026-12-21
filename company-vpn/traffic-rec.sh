#!/bin/sh
# Run every 60s as root by launchd (com.company.vpn-traffic). Appends per-label deltas of the pf
# accounting anchor (pf.sh) to traffic.log as "epoch label in_bytes out_bytes packets".
# Counter went down (rules reloaded / VPN reconnected) -> delta = current value. Keeps 7 days.
D=${VPN_DIR:-${0%/dotfiles/*}/.config/company-vpn}
LOG=$D/traffic.log
STATE=$D/.traffic.last
now=$(date +%s)
pfctl -a com.apple/company-vpn -sl 2>/dev/null | awk -v now="$now" -v state="$STATE" '
  NF >= 8 { i[$1] += $6; o[$1] += $8; p[$1] += $3; n++ }
  END {
    if (!n) exit   # anchor empty / pfctl failed: keep old state, log nothing
    while ((getline l < state) > 0) { split(l, f, " "); li[f[1]] = f[2]; lo[f[1]] = f[3]; lp[f[1]] = f[4] }
    close(state); printf "" > state
    for (k in p) {
      print k, i[k], o[k], p[k] > state
      if (p[k] < lp[k] || i[k] < li[k] || o[k] < lo[k]) { di = i[k]; dout = o[k]; dp = p[k] }
      else { di = i[k] - li[k]; dout = o[k] - lo[k]; dp = p[k] - lp[k] }
      if (dp > 0) print now, k, di, dout, dp
    }
  }' >> "$LOG"
first=$(head -1 "$LOG" 2>/dev/null | cut -d' ' -f1)
if [ -n "$first" ] && [ "$first" -lt $((now - 608400)) ]; then   # oldest line > 7d+1h: prune to 7d
  awk -v c=$((now - 604800)) '$1 >= c' "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
fi
exit 0
