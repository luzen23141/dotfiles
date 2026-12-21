#!/bin/sh
# Run every 60s as root by launchd (com.company.vpn-watchdog). Re-initiates 'company' when no CHILD_SA is
# INSTALLED. Covers two dead ends charon never recovers from on its own:
#   - MOBIKE path probing gives up after sleep/network change: IKE_SA deleted, no restart
#   - CHILD_SA rejected during IKE_AUTH ("no acceptable traffic selectors"): IKE_SA kept, no child, DPD stays happy
S=${SWANCTL:-/opt/homebrew/opt/strongswan/bin/swanctl}
sas=$($S --list-sas --ike company 2>/dev/null) || exit 0   # charon not up yet
case $sas in *INSTALLED*|*CONNECTING*) exit 0;; esac       # healthy, or an initiation is already in flight
echo "$(date '+%F %T') no CHILD_SA, initiating: $($S --initiate --child company --timeout 30 2>&1 | tail -1)"
exit 0
