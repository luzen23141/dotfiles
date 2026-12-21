#!/bin/bash
# Install / refresh the company VPN split tunnel. Idempotent: safe to re-run after any change here.
# Scripts come from this dir (git); secrets come from ~/.config/company-vpn (iCloud backup, not git).
# Asks for sudo only for /Library/LaunchDaemons and reloading charon's config.
set -euo pipefail
DIR=$(cd "$(dirname "$0")" && pwd)
CFG=$HOME/.config/company-vpn
E=/opt/homebrew/etc
SWANCTL=/opt/homebrew/opt/strongswan/bin/swanctl

# Root-run scripts derive ~/.config/company-vpn from their own path, so this dir must be ~/dotfiles/company-vpn.
[[ $DIR == "$HOME/dotfiles/company-vpn" ]] || { echo "錯誤：必須放在 ~/dotfiles/company-vpn（目前 $DIR）"; exit 1; }
[[ -x $SWANCTL ]] || { echo "錯誤：未安裝 strongSwan，先執行 brew install strongswan"; exit 1; }
for f in company.conf hosts client.pem client.key ca.pem; do
  [[ -s $CFG/$f ]] || { echo "錯誤：缺少 $CFG/$f，先從 iCloud 還原：bash ~/dotfiles/bin/backup.sh restore company-vpn"; exit 1; }
done
chmod 600 "$CFG/client.key"

# link SRC DEST: DEST becomes a symlink to SRC; an existing different file is moved to ~/.ai_trash
link() {
  [[ -L $2 && $(readlink "$2") == "$1" ]] && return 0
  mkdir -p "$(dirname "$2")" "$HOME/.ai_trash"
  if [[ -e $2 || -L $2 ]]; then mv "$2" "$HOME/.ai_trash/$(basename "$2")_$(date +%Y%m%d_%H%M%S)"; fi
  ln -s "$1" "$2"
  echo "連結 $2 -> $1"
}
link "$DIR/strongswan.conf" "$E/strongswan.d/company-vpn.conf"
link "$CFG/company.conf"    "$E/swanctl/conf.d/company.conf"
link "$CFG/client.pem"      "$E/swanctl/x509/company-client.pem"
link "$CFG/client.key"      "$E/swanctl/private/company-client.key"
link "$CFG/ca.pem"          "$E/swanctl/x509ca/company-ca.pem"

# Running charon picks up conn/cert changes here; a fresh install loads them via strongswan.conf start-scripts.
sudo "$SWANCTL" --load-all >/dev/null 2>&1 && echo "已重新載入 swanctl 設定" || echo "charon 尚未執行，略過 --load-all"

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
for p in "$DIR"/launchd/*.plist; do
  name=$(basename "$p"); dst=/Library/LaunchDaemons/$name; label=${name%.plist}
  sed "s#__HOME__#$HOME#g" "$p" > "$tmp"
  cmp -s "$tmp" "$dst" && continue
  sudo install -o root -g wheel -m 644 "$tmp" "$dst"
  sudo launchctl bootout "system/$label" 2>/dev/null || true
  sudo launchctl bootstrap system "$dst"
  echo "已更新並重新載入 $label"
done
echo "完成。檢查：route -n get <hosts 裡的 IP> | grep interface（應為 utunN）"
