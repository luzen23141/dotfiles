#!/bin/sh
# Load pf accounting rules for VPN hosts into anchor com.apple/company-vpn (no /etc/pf.conf edit needed:
# it already evaluates "com.apple/*"). Rules only pass + count; nothing is blocked.
# One catch-all rule per host, then one rule per "name:port[/port]" token in the hosts file label.
# pf uses the LAST matching rule, so port rules (later) win over the host rule. Counters reset on reload.
# Read counters: sudo pfctl -a com.apple/company-vpn -sl   (or: sudo vpn-traffic)
HOSTS=${0%/dotfiles/*}/.config/company-vpn/hosts
awk '/^[0-9]/ {
  ip = $1
  printf "pass out proto { tcp udp } to %s keep state label \"%s:*:%s\"\n", ip, ip, ($2 ~ /:/ ? "other" : $2)
  for (i = 2; i <= NF; i++) if ($i ~ /^[^:]+:[0-9\/]+$/) {
    split($i, a, ":"); n = split(a[2], ports, "/")
    for (j = 1; j <= n; j++) printf "pass out proto { tcp udp } to %s port %s keep state label \"%s:%s:%s\"\n", ip, ports[j], ip, ports[j], a[1]
  }
}' "$HOSTS" | pfctl -q -a com.apple/company-vpn -f - || exit 1
pfctl -s info 2>/dev/null | grep -q 'Status: Enabled' || pfctl -q -E >/dev/null 2>&1
exit 0
