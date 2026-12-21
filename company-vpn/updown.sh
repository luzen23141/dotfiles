#!/bin/sh
# strongSwan updown for 'company': CHILD_SA is 0.0.0.0/0 (server rejects narrowed TS on rekey),
# but only hosts listed in ~/.config/company-vpn/hosts get a route via the virtual-IP interface.
# IPsec policy matches src = virtual IP, so everything else (sourced from en0) bypasses the tunnel.
# Runs as root: the user's config dir is derived from this script's path (~/dotfiles/company-vpn/).
HOSTS=${0%/dotfiles/*}/.config/company-vpn/hosts
case "$PLUTO_VERB" in
  up-client)
    ifc=$(ifconfig | awk -v ip="$PLUTO_MY_SOURCEIP" '/^[a-z]/{i=$1} $1=="inet" && $2==ip {sub(":","",i); print i; exit}')
    [ -n "$ifc" ] || { logger -t company-vpn "no interface for $PLUTO_MY_SOURCEIP"; exit 1; }
    grep -Eo '^[0-9.]+' "$HOSTS" | while read -r ip; do
      route -qn delete -host "$ip" >/dev/null 2>&1
      route -qn add -host "$ip" -interface "$ifc" >/dev/null
    done
    "$(dirname "$0")/pf.sh" || logger -t company-vpn "pf accounting load failed" ;;
  down-client)
    grep -Eo '^[0-9.]+' "$HOSTS" | while read -r ip; do route -qn delete -host "$ip" >/dev/null 2>&1; done ;;
esac
exit 0
