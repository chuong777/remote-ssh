#!/bin/bash
# Usage: make-oneliners.sh [ssh|rustdesk] [max-hours, default 12]
#   ssh       setup-*:    SSH access for the helper, ended by the remote person
#   rustdesk  rustdesk-*: RustDesk pointed at the helper's server
# Mints a one-off tagged Tailscale key, valid 1 day, using the OAuth client in
# ~/.config/remote-ssh/oauth (CLIENT_ID=, CLIENT_SECRET=). The RustDesk server
# comes from ~/.config/remote-ssh/rustdesk (RD_HOST=, RD_KEY=).
# Prints a paste-once command for Mac and for Windows. Each fetches its script
# from GitHub at the last pushed commit, so later pushes can't change what was sent.
set -euo pipefail
dir=$(dirname "$0")
mode=${1:-ssh}
hours=${2:-12}
case $mode in ssh|rustdesk) ;; *) echo "usage: make-oneliners.sh [ssh|rustdesk] [max-hours]" >&2; exit 1 ;; esac

. ~/.config/remote-ssh/oauth
tok=$(curl -fsS https://api.tailscale.com/api/v2/oauth/token \
  -d "client_id=$CLIENT_ID" -d "client_secret=$CLIENT_SECRET" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
key=$(curl -fsS https://api.tailscale.com/api/v2/tailnet/-/keys \
  -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' \
  -d "{\"capabilities\":{\"devices\":{\"create\":{\"reusable\":false,\"ephemeral\":false,\"preauthorized\":true,\"tags\":[\"tag:remote-support\"]}}},\"expirySeconds\":86400,\"description\":\"remote$mode\"}" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["key"])')

sha=$(git -C "$dir" rev-parse '@{u}')
base="https://raw.githubusercontent.com/chuong777/remote-support/$sha"
if [ "$mode" = ssh ]; then
  mac=setup-mac.sh win=setup-windows.ps1
  args="$key '$(cat ~/.ssh/id_ed25519.pub)' $hours"
else
  . ~/.config/remote-ssh/rustdesk
  mac=rustdesk-mac.sh win=rustdesk-windows.ps1
  args="$key $RD_HOST '$RD_KEY'"
fi

echo "Mac (Terminal):"
echo "bash -c \"\$(curl -fsSL $base/$mac)\" $mode $args"
echo
echo "Windows (PowerShell as Administrator):"
echo "powershell -NoProfile -ExecutionPolicy Bypass -Command \"[Net.ServicePointManager]::SecurityProtocol='Tls12'; & ([scriptblock]::Create((irm $base/$win))) $args\""
